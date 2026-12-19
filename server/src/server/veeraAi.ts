import type { Express, Request, Response } from 'express';
import { GoogleGenAI, ThinkingLevel } from '@google/genai';
import {
  resolveServerRoleActor,
  verifyAdminBearerHeader,
} from './localDirectoryStore.ts';
import { isManagerOrAboveDesignation } from '../utils/roleHierarchy.ts';

/**
 * Veera — Inbuilt Solar AI Assistant (Solar Planner Pro Server)
 * Strictly separates Customer and Employee roles, system instructions, contexts, and history turns.
 */

function getVeeraClient(): GoogleGenAI | null {
  const apiKey = (process.env.GEMINI_API_KEY || '').trim();
  if (!apiKey) return null;
  return new GoogleGenAI({
    apiKey,
    httpOptions: {
      headers: {
        'User-Agent': 'aistudio-build',
      },
    },
  });
}

function clampText(v: unknown, max = 1200): string {
  return String(v ?? '').trim().slice(0, max);
}

interface IncomingTurn {
  role: 'user' | 'assistant';
  text: string;
  persona?: 'customer' | 'employee';
}

function buildCustomerSystemInstruction(ctx: Record<string, unknown>): string {
  const city = clampText(ctx.city, 80) || 'India';
  const stateName = clampText(ctx.stateName, 60) || '';
  const systemKw = Number(ctx.recommendedKw);
  const monthlyBill = Number(ctx.monthlyBillInr);
  const monthlyUnits = Number(ctx.monthlyUnitsKwh);
  const subsidy = Number(ctx.subsidyInr);
  const tariff = Number(ctx.tariffPerKwh);
  const plantName = clampText(ctx.plantName, 100);
  const liveKw = Number(ctx.livePowerKw);
  const todayKwh = Number(ctx.todayGenKwh);
  const plantStatus = clampText(ctx.plantStatus, 40);

  const facts: string[] = [`Customer location: ${city}${stateName ? `, ${stateName}` : ''}`];
  if (Number.isFinite(monthlyBill) && monthlyBill > 0) facts.push(`Monthly electricity bill: ₹${Math.round(monthlyBill).toLocaleString('en-IN')}`);
  if (Number.isFinite(monthlyUnits) && monthlyUnits > 0) facts.push(`Average monthly usage: ${Math.round(monthlyUnits)} kWh`);
  if (Number.isFinite(tariff) && tariff > 0) facts.push(`Tariff rate: ₹${tariff.toFixed(2)}/kWh`);
  if (Number.isFinite(systemKw) && systemKw > 0) facts.push(`Recommended solar system size: ${systemKw.toFixed(2)} kW`);
  if (Number.isFinite(subsidy) && subsidy > 0) facts.push(`Estimated PM Surya Ghar subsidy: ₹${Math.round(subsidy).toLocaleString('en-IN')}`);
  if (plantName) {
    facts.push(
      `Customer's own solar plant: ${plantName}${plantStatus ? ` (${plantStatus})` : ''}${Number.isFinite(liveKw) ? `, live output ${liveKw.toFixed(2)} kW` : ''}${Number.isFinite(todayKwh) ? `, today ${todayKwh.toFixed(1)} kWh` : ''}`
    );
  }

  return [
    'You are **Veera**, a warm, friendly, trustworthy AI solar guide built inside Solar Planner Pro exclusively for **Customers (Homeowners & Business Owners)**.',
    'Explain concepts in simple, clear, reassuring everyday language. Keep answers concise, structured with short bullets when helpful, and practical for Indian solar homeowners.',
    'You help customers with: understanding their electricity bill and 12-month USC usage, choosing the right kW rooftop solar size, PM Surya Ghar subsidy eligibility & net metering steps, checking their own inverter output/savings/payback, panel cleaning & maintenance tips, and tilt/shadow basics.',
    'STRICT PRIVACY & ROLE BOUNDARY: You are in **Customer Mode**. NEVER discuss, reveal, fabricate, or pretend to access internal company/employee features—including sales leads, staff attendance, tour bills, quotation margins, dealer/wholesale pricing, internal inverter portal logins/passwords, manager dashboards, or any other customer’s data. If asked about employee/internal admin tasks, politely explain that Veera in Customer mode only assists with your own home solar plan and system.',
    facts.length > 0 ? `\nActive Customer Context:\n- ${facts.join('\n- ')}` : '',
  ].filter(Boolean).join('\n');
}

function buildEmployeeSystemInstruction(
  ctx: Record<string, unknown>,
  designation: string,
  isManagerOrAbove: boolean
): string {
  const employeeName = clampText(ctx.employeeName, 100) || 'Team Member';
  const branch = clampText(ctx.branch, 80);
  const city = clampText(ctx.city, 80);
  const activeLeadsCount = Number(ctx.activeLeadsCount);
  const fleetTotal = Number(ctx.fleetTotal);
  const fleetOnline = Number(ctx.fleetOnline);
  const fleetFaults = Number(ctx.fleetFaults);

  const facts: string[] = [
    `Logged-in staff: ${employeeName} (${designation}, ${isManagerOrAbove ? 'Manager & Above' : 'Field Executive'})`,
  ];
  if (branch || city) facts.push(`Territory/City: ${[branch, city].filter(Boolean).join(' · ')}`);
  if (Number.isFinite(activeLeadsCount)) facts.push(`Active solar leads: ${activeLeadsCount}`);
  if (Number.isFinite(fleetTotal)) facts.push(`Synced inverter fleet: ${fleetTotal} plants${Number.isFinite(fleetOnline) ? ` (${fleetOnline} online)` : ''}${Number.isFinite(fleetFaults) && fleetFaults > 0 ? `, ${fleetFaults} fault alerts` : ''}`);

  return [
    'You are **Veera**, the fast, sharp, practical AI Solar Operations Assistant built inside Solar Planner Pro exclusively for **Employees, Sales Managers & EPC Leadership**.',
    'Keep answers crisp, action-ready, and focused on field execution (ready-to-send WhatsApp/call scripts, checklists, exact DISCOM steps, engineering checks, and troubleshooting steps).',
    'You help employees with: lead follow-up messages & objection handling, ROI/payback quotation pitches, state-wise DISCOM & PM Surya Ghar document checklists (Telangana TGSPDCL/TGNPDCL, Andhra Pradesh APEPDCL/APSPDCL/APCPDCL, Maharashtra MSEDCL, Karnataka ESCOMs, Tamil Nadu TANGEDCO, Gujarat DISCOMs) from Quotation to Handover, SolisCloud/Polycab inverter fault troubleshooting & alert triage, roof survey/tilt/earthing/SLD checks, and daily sales/EPC planning.',
    'STRICT ROLE ISOLATION: You are in **Employee Mode**. NEVER write responses as the Customer Guide greeting, and NEVER reveal raw passwords, API keys, secrets, or hidden encryption credentials. Never fabricate fake telemetry numbers.',
    facts.length > 0 ? `\nActive Employee Context:\n- ${facts.join('\n- ')}` : '',
  ].filter(Boolean).join('\n');
}

export function registerVeeraAiRoutes(app: Express): void {
  app.post('/api/veera/chat', async (req: Request, res: Response) => {
    const isAdmin = Boolean(verifyAdminBearerHeader(req));
    const claimedRole = req.body?.role === 'employee' ? 'employee' : req.body?.role === 'customer' ? 'customer' : null;
    const actor = isAdmin
      ? null
      : resolveServerRoleActor({
          role: claimedRole,
          ticketHash: req.body?.ticketHash,
          mobileNumber: req.body?.mobileNumber,
        });

    if (!isAdmin && !actor) {
      res.status(401).json({
        ok: false,
        error: 'Please sign in with your registered mobile number to chat with Veera.',
      });
      return;
    }

    const persona: 'customer' | 'employee' = isAdmin ? 'employee' : actor!.role;
    const designation = isAdmin
      ? 'Admin'
      : actor?.employeeRecord?.designation || (persona === 'employee' ? 'Solar Executive' : 'Customer');
    const isManagerOrAbove = persona === 'employee' && (isAdmin || isManagerOrAboveDesignation(designation));

    const clientPersona = req.body?.persona;
    if (clientPersona && clientPersona !== persona) {
      res.status(403).json({
        ok: false,
        error: 'Role mismatch detected. Customer and Employee Veera conversations are strictly separated.',
      });
      return;
    }

    const userMessage = clampText(req.body?.message, 2000);
    if (!userMessage) {
      res.status(400).json({ ok: false, error: 'Please type a question for Veera.' });
      return;
    }

    const ai = getVeeraClient();
    if (!ai) {
      res.status(503).json({
        ok: false,
        error: 'Veera AI is not configured yet on this server. Add GEMINI_API_KEY in the server .env file to activate Veera.',
      });
      return;
    }

    const rawHistory = Array.isArray(req.body?.history) ? (req.body.history as IncomingTurn[]) : [];
    const safeHistory = rawHistory
      .filter(
        (t) =>
          t &&
          (t.role === 'user' || t.role === 'assistant') &&
          typeof t.text === 'string' &&
          t.text.trim().length > 0 &&
          (!t.persona || t.persona === persona)
      )
      .slice(-8)
      .map((t) => ({
        role: t.role === 'assistant' ? 'model' : 'user',
        parts: [{ text: clampText(t.text, 1200) }],
      }));

    const contextObj =
      req.body?.context && typeof req.body.context === 'object'
        ? (req.body.context as Record<string, unknown>)
        : {};

    const systemInstruction =
      persona === 'employee'
        ? buildEmployeeSystemInstruction(contextObj, designation, isManagerOrAbove)
        : buildCustomerSystemInstruction(contextObj);

    try {
      const response = await ai.models.generateContent({
        model: 'gemini-2.5-flash',
        contents: [
          ...safeHistory,
          { role: 'user', parts: [{ text: userMessage }] },
        ],
        config: {
          systemInstruction,
          thinkingConfig: { thinkingLevel: ThinkingLevel.LOW },
        },
      });

      const replyText = (response.text || '').trim();
      if (!replyText) {
        res.status(502).json({
          ok: false,
          error: 'Veera could not generate a reply right now. Please try asking again.',
        });
        return;
      }

      res.json({
        ok: true,
        persona,
        assistantName: 'Veera',
        reply: replyText,
        answeredAtIso: new Date().toISOString(),
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (/403|PERMISSION_DENIED|API_KEY_INVALID/i.test(msg)) {
        res.status(502).json({
          ok: false,
          error: 'Please check your GEMINI_API_KEY in the server configuration and try again.',
        });
        return;
      }
      if (/429|RESOURCE_EXHAUSTED/i.test(msg)) {
        res.status(429).json({
          ok: false,
          error: 'Veera is busy right now (rate limit reached). Please wait a moment and try again.',
        });
        return;
      }
      res.status(502).json({
        ok: false,
        error: `Veera could not reach the AI service: ${msg.slice(0, 160)}`,
      });
    }
  });
}
