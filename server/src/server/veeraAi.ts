import fs from 'fs';
import path from 'path';
import type { Express, Request, Response } from 'express';
import { GoogleGenAI } from '@google/genai';
import {
  resolveServerRoleActor,
  verifyAdminBearerHeader,
} from './localDirectoryStore.ts';
import { resolveCentralSessionFromRequest } from './centralAuthDb.ts';
import { isManagerOrAboveDesignation } from '../utils/roleHierarchy.ts';

/**
 * Veera — Inbuilt Voice + Chat Solar AI Assistant (Solar Planner Pro Server)
 * Compatible with @google/genai ^1.29.0 (uses ai.models.generateContent safely with gemini-2.5-flash).
 * Strictly separates Customer and Employee personas, contexts, and chat history.
 */

const INTRO_AUDIO_PATH = path.resolve(process.cwd(), 'assets', 'veera_intro.m4a');
const VEERA_VOICE_STYLE =
  'Warm, calm, soft-spoken, reassuring Indian male voice speaking clearly at a relaxed natural pace.';
const ALLOWED_AUDIO_MIMES = new Set([
  'audio/webm',
  'audio/mp4',
  'audio/m4a',
  'audio/x-m4a',
  'audio/wav',
  'audio/x-wav',
  'audio/ogg',
  'audio/mpeg',
  'audio/mp3',
  'audio/aac',
]);

function getVeeraClient(): GoogleGenAI | null {
  const apiKey = (process.env.GEMINI_API_KEY || '').trim();
  if (!apiKey) return null;
  return new GoogleGenAI({
    apiKey,
    httpOptions: { headers: { 'User-Agent': 'aistudio-build' } },
  });
}

function clampText(v: unknown, max = 1200): string {
  return String(v ?? '').trim().slice(0, max);
}

function normalizeAudioMime(raw: unknown): string {
  const base = String(raw ?? '').split(';')[0].trim().toLowerCase();
  if (!base) return 'audio/webm';
  if (base === 'audio/m4a' || base === 'audio/x-m4a') return 'audio/mp4';
  if (base === 'audio/x-wav') return 'audio/wav';
  if (base === 'audio/mp3') return 'audio/mpeg';
  return base;
}

function toSpokenText(raw: string): string {
  return raw
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
    .replace(/https?:\/\/\S+/g, '')
    .replace(/[*_~#>]+/g, '')
    .replace(/₹\s*/g, 'rupees ')
    .replace(/kWp/gi, 'kilowatt peak')
    .replace(/kWh/gi, 'units')
    .replace(/\bkW\b/g, 'kilowatt')
    .replace(/^\s*[-•]\s+/gm, '')
    .replace(/\s*\n+\s*/g, '. ')
    .replace(/\s{2,}/g, ' ')
    .trim()
    .slice(0, 900);
}

interface IncomingTurn {
  role: 'user' | 'assistant';
  text: string;
  persona?: 'customer' | 'employee';
}

interface ResolvedVeeraActor {
  persona: 'customer' | 'employee';
  designation: string;
  isManagerOrAbove: boolean;
}

function resolveVeeraActor(req: Request): {
  actor: ResolvedVeeraActor | null;
  errorStatus?: number;
  errorMessage?: string;
} {
  if (verifyAdminBearerHeader(req)) {
    return { actor: { persona: 'employee', designation: 'Admin', isManagerOrAbove: true } };
  }

  const centralSession = resolveCentralSessionFromRequest(req);
  if (centralSession) {
    const persona: 'customer' | 'employee' =
      centralSession.role === 'employee' || centralSession.role === 'admin' ? 'employee' : 'customer';
    const designation =
      centralSession.role === 'admin'
        ? 'Admin'
        : centralSession.designation || (persona === 'employee' ? 'Solar Executive' : 'Customer');
    const clientPersona = req.body?.persona;
    if (clientPersona && clientPersona !== persona) {
      return {
        actor: null,
        errorStatus: 403,
        errorMessage: 'Role mismatch detected. Customer and Employee Veera conversations are strictly separated.',
      };
    }
    return {
      actor: {
        persona,
        designation,
        isManagerOrAbove: persona === 'employee' && (centralSession.role === 'admin' || isManagerOrAboveDesignation(designation)),
      },
    };
  }

  const claimedRole = req.body?.role === 'employee' ? 'employee' : req.body?.role === 'customer' ? 'customer' : null;
  const legacyActor = resolveServerRoleActor({
    role: claimedRole,
    ticketHash: req.body?.ticketHash,
    mobileNumber: req.body?.mobileNumber,
  });
  if (!legacyActor) {
    return {
      actor: null,
      errorStatus: 401,
      errorMessage: 'Please sign in with your registered mobile number to talk or chat with Veera.',
    };
  }
  const persona: 'customer' | 'employee' = legacyActor.role;
  const designation = legacyActor.employeeRecord?.designation || (persona === 'employee' ? 'Solar Executive' : 'Customer');
  const clientPersona = req.body?.persona;
  if (clientPersona && clientPersona !== persona) {
    return {
      actor: null,
      errorStatus: 403,
      errorMessage: 'Role mismatch detected. Customer and Employee Veera conversations are strictly separated.',
    };
  }
  return {
    actor: {
      persona,
      designation,
      isManagerOrAbove: persona === 'employee' && isManagerOrAboveDesignation(designation),
    },
  };
}

function buildCustomerSystemInstruction(ctx: Record<string, unknown>, forVoice: boolean): string {
  const city = clampText(ctx.city, 80) || 'India';
  const stateName = clampText(ctx.stateName, 60) || '';
  const systemKw = Number(ctx.recommendedKw);
  const tariff = Number(ctx.tariffPerKwh);
  const plantName = clampText(ctx.plantName, 100);
  const liveKw = Number(ctx.livePowerKw);
  const todayKwh = Number(ctx.todayGenKwh);
  const facts = [`Customer location: ${city}${stateName ? `, ${stateName}` : ''}`];
  if (Number.isFinite(tariff) && tariff > 0) facts.push(`Tariff rate: ₹${tariff.toFixed(2)}/kWh`);
  if (Number.isFinite(systemKw) && systemKw > 0) facts.push(`Recommended system: ${systemKw.toFixed(2)} kW`);
  if (plantName) facts.push(`Customer solar plant: ${plantName}, live ${Number.isFinite(liveKw) ? liveKw.toFixed(2) : 0} kW, today ${Number.isFinite(todayKwh) ? todayKwh.toFixed(1) : 0} kWh`);
  return [
    'You are Veera, a warm, calm, reassuring AI solar guide inside Solar Planner Pro exclusively for Customers.',
    forVoice
      ? 'This is a voice conversation. Reply in 2 to 4 short, warm, natural spoken sentences with no markdown or bullets.'
      : 'Use simple, clear, practical language for Indian solar homeowners.',
    'STRICT PRIVACY: Never discuss or reveal internal employee features (leads, margins, attendance, tour bills, logins, passwords, or other customers).',
    `Active Customer Context:\n- ${facts.join('\n- ')}`,
  ].join('\n');
}

function buildEmployeeSystemInstruction(ctx: Record<string, unknown>, designation: string, isManagerOrAbove: boolean, forVoice: boolean): string {
  const name = clampText(ctx.employeeName, 100) || 'Team Member';
  const branch = clampText(ctx.branch, 80);
  const fleetTotal = Number(ctx.fleetTotal);
  const fleetOnline = Number(ctx.fleetOnline);
  const facts = [`Staff: ${name} (${designation}, ${isManagerOrAbove ? 'Manager & Above' : 'Field Executive'})`];
  if (branch) facts.push(`Branch: ${branch}`);
  if (Number.isFinite(fleetTotal)) facts.push(`Inverter fleet: ${fleetTotal} plants (${Number.isFinite(fleetOnline) ? fleetOnline : 0} online)`);
  return [
    'You are Veera, the fast, calm, practical AI Solar Operations Assistant inside Solar Planner Pro exclusively for Employees & Managers.',
    forVoice
      ? 'This is a voice conversation. Reply in 2 to 4 crisp natural spoken sentences with no markdown or bullets.'
      : 'Give crisp, action-ready scripts, DISCOM document checklists, ROI pitches, and inverter troubleshooting steps.',
    'STRICT ISOLATION: Never answer as Customer Guide and never reveal passwords, API keys, or secrets.',
    `Active Employee Context:\n- ${facts.join('\n- ')}`,
  ].join('\n');
}

async function generateVeeraReply(params: {
  actor: ResolvedVeeraActor;
  userMessage: string;
  rawHistory: unknown;
  contextObj: Record<string, unknown>;
  forVoice: boolean;
}): Promise<{ ok: true; reply: string } | { ok: false; status: number; error: string }> {
  const ai = getVeeraClient();
  if (!ai) {
    return { ok: false, status: 503, error: 'Veera AI is not configured on this server (missing GEMINI_API_KEY).' };
  }
  const rawHistory = Array.isArray(params.rawHistory) ? (params.rawHistory as IncomingTurn[]) : [];
  const safeHistory = rawHistory
    .filter((t) => t && (t.role === 'user' || t.role === 'assistant') && typeof t.text === 'string' && t.text.trim() && (!t.persona || t.persona === params.actor.persona))
    .slice(-8)
    .map((t) => ({ role: t.role === 'assistant' ? 'model' : 'user', parts: [{ text: clampText(t.text, 1200) }] }));
  const systemInstruction = params.actor.persona === 'employee'
    ? buildEmployeeSystemInstruction(params.contextObj, params.actor.designation, params.actor.isManagerOrAbove, params.forVoice)
    : buildCustomerSystemInstruction(params.contextObj, params.forVoice);
  try {
    const response = await ai.models.generateContent({
      model: 'gemini-2.5-flash',
      contents: [...safeHistory, { role: 'user', parts: [{ text: params.userMessage }] }],
      config: { systemInstruction },
    });
    const reply = (response.text || '').trim();
    if (!reply) return { ok: false, status: 502, error: 'Veera received an empty reply. Please try again.' };
    return { ok: true, reply };
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    if (/403|PERMISSION_DENIED|API_KEY_INVALID/i.test(msg)) {
      return { ok: false, status: 502, error: 'Please check GEMINI_API_KEY in the server configuration.' };
    }
    if (/429|RESOURCE_EXHAUSTED/i.test(msg)) {
      return { ok: false, status: 429, error: 'Veera is busy right now. Please wait a moment and retry.' };
    }
    return { ok: false, status: 502, error: `Veera could not reach the AI service: ${msg.slice(0, 160)}` };
  }
}

async function synthesizeVeeraSpeech(rawText: string): Promise<{ ok: true; audioBase64: string; mimeType: string } | { ok: false; error: string }> {
  const spoken = toSpokenText(rawText);
  if (!spoken) return { ok: false, error: 'No speakable text provided.' };
  const norm = spoken.toLowerCase().replace(/[^a-z\s]/g, '').replace(/\s+/g, ' ').trim();
  if ((norm === 'hello my name is veera how can i help you' || norm === 'hi my name is veera how can i help you') && fs.existsSync(INTRO_AUDIO_PATH)) {
    return { ok: true, audioBase64: fs.readFileSync(INTRO_AUDIO_PATH).toString('base64'), mimeType: 'audio/mp4' };
  }
  const apiKey = (process.env.GEMINI_API_KEY || '').trim();
  if (!apiKey) return { ok: false, error: 'Voice synthesis unavailable (missing GEMINI_API_KEY).' };
  try {
    const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/interactions?key=${encodeURIComponent(apiKey)}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'User-Agent': 'aistudio-build' },
      body: JSON.stringify({
        model: 'gemini-3.8-flash-lite-tts',
        input: [{ type: 'text', text: spoken, annotations: [{ type: 'speech_metadata', style: VEERA_VOICE_STYLE }] }],
        response_format: { type: 'audio' },
        generation_config: { speech_config: [{ language: 'en-IN', voice: 'Charon' }] },
        store: false,
      }),
    });
    const j = (await r.json()) as { output_audio?: { data?: string; mime_type?: string }; error?: { message?: string } };
    if (r.ok && j?.output_audio?.data) {
      return { ok: true, audioBase64: j.output_audio.data, mimeType: j.output_audio.mime_type || 'audio/wav' };
    }
    return { ok: false, error: j?.error?.message?.slice(0, 140) || 'Voice synthesis unavailable right now.' };
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message.slice(0, 140) : 'Voice synthesis failed.' };
  }
}

export function registerVeeraAiRoutes(app: Express): void {
  app.get('/api/veera/intro-audio', (_req: Request, res: Response) => {
    if (!fs.existsSync(INTRO_AUDIO_PATH)) {
      res.status(404).json({ ok: false, error: 'Veera intro audio not found.' });
      return;
    }
    res.setHeader('Content-Type', 'audio/mp4');
    res.setHeader('Cache-Control', 'public, max-age=86400');
    res.sendFile(INTRO_AUDIO_PATH);
  });

  app.post('/api/veera/chat', async (req: Request, res: Response) => {
    const auth = resolveVeeraActor(req);
    if (!auth.actor) {
      res.status(auth.errorStatus || 401).json({ ok: false, error: auth.errorMessage });
      return;
    }
    const userMessage = clampText(req.body?.message, 2000);
    if (!userMessage) {
      res.status(400).json({ ok: false, error: 'Please type a question for Veera.' });
      return;
    }
    const wantAudio = Boolean(req.body?.wantAudio);
    const contextObj = req.body?.context && typeof req.body.context === 'object' ? (req.body.context as Record<string, unknown>) : {};
    const answer = await generateVeeraReply({ actor: auth.actor, userMessage, rawHistory: req.body?.history, contextObj, forVoice: wantAudio });
    if (!answer.ok) {
      res.status(answer.status).json({ ok: false, error: answer.error });
      return;
    }
    const tts = wantAudio ? await synthesizeVeeraSpeech(answer.reply) : null;
    res.json({
      ok: true,
      persona: auth.actor.persona,
      assistantName: 'Veera',
      reply: answer.reply,
      audioBase64: tts && tts.ok ? tts.audioBase64 : undefined,
      audioMimeType: tts && tts.ok ? tts.mimeType : undefined,
      audioError: tts && !tts.ok ? tts.error : undefined,
      answeredAtIso: new Date().toISOString(),
    });
  });

  app.post('/api/veera/speak', async (req: Request, res: Response) => {
    const auth = resolveVeeraActor(req);
    if (!auth.actor) {
      res.status(auth.errorStatus || 401).json({ ok: false, error: auth.errorMessage });
      return;
    }
    const text = clampText(req.body?.text, 1200);
    if (!text) {
      res.status(400).json({ ok: false, error: 'Provide text to speak.' });
      return;
    }
    const tts = await synthesizeVeeraSpeech(text);
    if (!tts.ok) {
      res.status(502).json({ ok: false, error: tts.error });
      return;
    }
    res.json({ ok: true, persona: auth.actor.persona, audioBase64: tts.audioBase64, audioMimeType: tts.mimeType });
  });

  app.post('/api/veera/voice-chat', async (req: Request, res: Response) => {
    const auth = resolveVeeraActor(req);
    if (!auth.actor) {
      res.status(auth.errorStatus || 401).json({ ok: false, error: auth.errorMessage });
      return;
    }
    const cleaned = String(req.body?.audioBase64 ?? '').trim().replace(/^data:[^;]+;base64,/i, '');
    if (!cleaned) {
      res.status(400).json({ ok: false, error: 'No audio recording received.' });
      return;
    }
    const mimeType = normalizeAudioMime(req.body?.audioMimeType);
    if (!ALLOWED_AUDIO_MIMES.has(mimeType)) {
      res.status(400).json({ ok: false, error: `Unsupported audio format (${mimeType}).` });
      return;
    }
    const ai = getVeeraClient();
    if (!ai) {
      res.status(503).json({ ok: false, error: 'Veera AI is not configured on this server (missing GEMINI_API_KEY).' });
      return;
    }
    let transcript = '';
    try {
      const stt = await ai.models.generateContent({
        model: 'gemini-2.5-flash',
        contents: [
          {
            role: 'user',
            parts: [
              { inlineData: { data: cleaned, mimeType } },
              { text: 'Transcribe this spoken question verbatim. Reply with only the transcript.' },
            ],
          },
        ],
      });
      transcript = (stt.text || '').trim();
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      res.status(502).json({ ok: false, error: `Could not understand recording: ${msg.slice(0, 140)}` });
      return;
    }
    if (!transcript) {
      res.status(400).json({ ok: false, error: 'Could not hear clear speech. Please try again.' });
      return;
    }
    const contextObj = req.body?.context && typeof req.body.context === 'object' ? (req.body.context as Record<string, unknown>) : {};
    const answer = await generateVeeraReply({ actor: auth.actor, userMessage: transcript, rawHistory: req.body?.history, contextObj, forVoice: true });
    if (!answer.ok) {
      res.status(answer.status).json({ ok: false, transcript, error: answer.error });
      return;
    }
    const tts = await synthesizeVeeraSpeech(answer.reply);
    res.json({
      ok: true,
      persona: auth.actor.persona,
      assistantName: 'Veera',
      transcript,
      reply: answer.reply,
      audioBase64: tts.ok ? tts.audioBase64 : undefined,
      audioMimeType: tts.ok ? tts.mimeType : undefined,
      audioError: tts.ok ? undefined : tts.error,
      answeredAtIso: new Date().toISOString(),
    });
  });
}
