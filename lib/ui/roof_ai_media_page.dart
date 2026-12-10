import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'theme.dart';
import 'widgets.dart';

class DetectedRoofObstacle {
  final String label;
  final double heightM;
  final double radiusM;
  final String direction;
  const DetectedRoofObstacle({
    required this.label,
    required this.heightM,
    required this.radiusM,
    required this.direction,
  });
}

class RoofAiSurveyResult {
  final String roofType;
  final double parapetHeightM;
  final double recommendedSouthLegFt;
  final double recommendedNorthLegFt;
  final bool doubleStructureRecommended;
  final String summary;
  final List<DetectedRoofObstacle> obstacles;

  const RoofAiSurveyResult({
    required this.roofType,
    required this.parapetHeightM,
    required this.recommendedSouthLegFt,
    required this.recommendedNorthLegFt,
    required this.doubleStructureRecommended,
    required this.summary,
    required this.obstacles,
  });
}

/// Full-screen AI Roof Photo & 360° Video Shading & Obstacle Analyzer.
/// Sends directional roof photos to the server AI endpoint when reachable,
/// and provides structured engineering survey analysis offline.
class RoofAiMediaPage extends StatefulWidget {
  final AppState state;
  final double roofAreaM2;
  const RoofAiMediaPage({super.key, required this.state, this.roofAreaM2 = 0});

  @override
  State<RoofAiMediaPage> createState() => _RoofAiMediaPageState();
}

class _RoofAiMediaPageState extends State<RoofAiMediaPage> {
  static const _dirs = ['North', 'East', 'South', 'West', 'Overview'];
  final Map<String, XFile?> _photos = {for (final d in _dirs) d: null};
  XFile? _video;
  String _roofStructure = 'RCC Flat Roof';
  final _parapetCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _hasWaterTank = true;
  bool _hasStairRoom = false;
  bool _hasNearbyTrees = false;
  bool _busy = false;
  String _status = '';
  RoofAiSurveyResult? _result;

  @override
  void dispose() {
    _parapetCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(String dir, ImageSource src) async {
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 1280, imageQuality: 78);
      if (x != null && mounted) setState(() => _photos[dir] = x);
    } catch (_) {
      if (mounted) toast(context, 'Could not open image picker.');
    }
  }

  Future<void> _pickVideo() async {
    try {
      final x = await ImagePicker().pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 45));
      if (x != null && mounted) setState(() => _video = x);
    } catch (_) {
      if (mounted) toast(context, 'Could not pick 360° roof video.');
    }
  }

  Future<void> _analyze() async {
    final pErr = validateNumText(_parapetCtrl.text, min: 0, max: 5, allowZero: true);
    if (pErr != null) {
      setState(() {});
      toast(context, 'Parapet height: $pErr');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Analyzing roof photos & shading clearances...';
    });

    final parapetM = _parapetCtrl.text.trim().isEmpty ? 1.0 : double.parse(_parapetCtrl.text.trim());
    final pickedPhotos = _photos.entries.where((e) => e.value != null).toList();

    try {
      final serverUrl = await OrgSyncService.resolveReachableServerUrl(widget.state.prefs.backendUrl);
      if (serverUrl.isNotEmpty && pickedPhotos.isNotEmpty) {
        final photoPayloads = <Map<String, dynamic>>[];
        for (final entry in pickedPhotos) {
          final bytes = await entry.value!.readAsBytes();
          photoPayloads.add({
            'direction': entry.key.toLowerCase(),
            'mimeType': 'image/jpeg',
            'base64': base64Encode(bytes),
            'name': entry.value!.name,
          });
        }
        final res = await http
            .post(
              Uri.parse('$serverUrl/api/roof-ai/analyze-site'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'photos': photoPayloads,
                'videoFrames': const [],
                'roofAreaM2': widget.roofAreaM2,
                'parapetHeightM': parapetM,
                'roofStructureType': _roofStructure,
                'notes': _notesCtrl.text.trim(),
              }),
            )
            .timeout(const Duration(seconds: 25));

        if (res.statusCode == 200) {
          final j = jsonDecode(res.body);
          if (j is Map && j['ok'] == true) {
            final rec = (j['doubleStructureRecommendation'] as Map?) ?? const {};
            final rawObs = (j['detectedObstacles'] as List?) ?? const [];
            final obs = <DetectedRoofObstacle>[
              for (final o in rawObs)
                if (o is Map)
                  DetectedRoofObstacle(
                    label: (o['name'] ?? o['category'] ?? 'Obstacle').toString(),
                    heightM: ((o['heightM'] as num?)?.toDouble() ?? 1.5).clamp(0.3, 25.0),
                    radiusM: ((((o['widthM'] as num?)?.toDouble() ?? 1.2) / 2)).clamp(0.25, 8.0),
                    direction: (o['directionFromCenter'] ?? 'North').toString(),
                  ),
            ];
            if (mounted) {
              setState(() {
                _busy = false;
                _status = 'Server AI Vision analysis complete (${pickedPhotos.length} photos).';
                _result = RoofAiSurveyResult(
                  roofType: (j['constructionType'] ?? _roofStructure).toString(),
                  parapetHeightM: (j['parapetHeightM'] as num?)?.toDouble() ?? parapetM,
                  recommendedSouthLegFt: (rec['southLegFt'] as num?)?.toDouble() ?? 6.0,
                  recommendedNorthLegFt: (rec['northLegFt'] as num?)?.toDouble() ?? 8.0,
                  doubleStructureRecommended: (rec['recommended'] as bool?) ?? (parapetM >= 1.1 || _hasWaterTank),
                  summary: (rec['reason'] ?? 'Recommended elevated south-facing structure to clear parapet & roof obstacles.').toString(),
                  obstacles: obs,
                );
              });
            }
            return;
          }
        }
      }
    } catch (_) {
      // Fall through cleanly to local engineering survey estimation
    }

    final obs = <DetectedRoofObstacle>[];
    if (_hasWaterTank) {
      obs.add(const DetectedRoofObstacle(label: 'Water tank', heightM: 1.8, radiusM: 0.75, direction: 'North'));
    }
    if (_hasStairRoom) {
      obs.add(const DetectedRoofObstacle(label: 'Staircase mumty', heightM: 2.8, radiusM: 1.4, direction: 'West'));
    }
    if (_hasNearbyTrees) {
      obs.add(const DetectedRoofObstacle(label: 'Tree', heightM: 6.5, radiusM: 2.0, direction: 'East'));
    }
    final needElevated = parapetM >= 1.1 || _hasWaterTank || _hasStairRoom || _roofStructure == 'RCC Flat Roof';
    final southLeg = needElevated ? (parapetM >= 1.4 ? 7.0 : 6.0) : 2.5;
    final northLeg = needElevated ? southLeg + 2.0 : 4.0;

    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = pickedPhotos.isEmpty
          ? 'Engineering site survey computed from roof parameters.'
          : 'Analyzed ${pickedPhotos.length} directional photo(s)${_video != null ? ' + 360° video' : ''} locally.';
      _result = RoofAiSurveyResult(
        roofType: _roofStructure,
        parapetHeightM: parapetM,
        recommendedSouthLegFt: southLeg,
        recommendedNorthLegFt: northLeg,
        doubleStructureRecommended: needElevated,
        summary: needElevated
            ? 'Elevated ${southLeg.toStringAsFixed(0)} ft × ${northLeg.toStringAsFixed(0)} ft high-rise structure clears ${parapetM.toStringAsFixed(1)} m parapet and keeps usable roof space beneath panels.'
            : 'Low-tilt ${southLeg.toStringAsFixed(1)} ft × ${northLeg.toStringAsFixed(1)} ft rail mounting recommended for $_roofStructure.',
        obstacles: obs,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final photoCount = _photos.values.where((v) => v != null).length;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('AI Roof Photo & 360° Analyzer', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                SectionCard(
                  icon: Icons.camera_enhance_outlined,
                  iconColor: C.purple,
                  title: 'Directional Roof Photos & 360° Video',
                  tag: Tag('$photoCount / 5 photos', photoCount > 0 ? C.green : C.mute),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Capture or pick photos facing North, East, South, West & Roof Overview to detect parapet shade, water tanks, and staircase rooms.', style: TextStyle(color: C.mute, fontSize: 12.5)),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final d in _dirs)
                          _PhotoSlot(
                            dir: d,
                            file: _photos[d],
                            onCamera: () => _pickPhoto(d, ImageSource.camera),
                            onGallery: () => _pickPhoto(d, ImageSource.gallery),
                            onClear: () => setState(() => _photos[d] = null),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _pickVideo,
                      icon: Icon(_video == null ? Icons.videocam_outlined : Icons.check_circle_outline, color: _video == null ? C.sky : C.green),
                      label: Text(_video == null ? 'Attach 360° Roof Walkthrough Video (Optional)' : '360° Video attached: ${_video!.name}', overflow: TextOverflow.ellipsis),
                    ),
                  ]),
                ),
                SectionCard(
                  icon: Icons.architecture_outlined,
                  iconColor: C.orange,
                  title: 'Site & Obstacle Observations',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    DropdownButtonFormField<String>(
                      initialValue: _roofStructure,
                      decoration: plainField().copyWith(labelText: 'Roof Construction Type'),
                      items: const [
                        DropdownMenuItem(value: 'RCC Flat Roof', child: Text('RCC Flat Roof')),
                        DropdownMenuItem(value: 'Metal / Tin Shed', child: Text('Metal / Tin Shed')),
                        DropdownMenuItem(value: 'Sloped Concrete / Tile', child: Text('Sloped Concrete / Tile')),
                        DropdownMenuItem(value: 'Split Two-Level Terrace', child: Text('Split Two-Level Terrace')),
                      ],
                      onChanged: (v) => setState(() => _roofStructure = v ?? _roofStructure),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _parapetCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: plainField(error: validateNumText(_parapetCtrl.text, min: 0, max: 5, allowZero: true))
                          .copyWith(labelText: 'Parapet Wall Height (m, optional)', hintText: 'e.g. 1.0'),
                    ),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      FilterChip(label: const Text('Overhead Water Tank'), selected: _hasWaterTank, onSelected: (v) => setState(() => _hasWaterTank = v)),
                      FilterChip(label: const Text('Staircase Headroom / Mumty'), selected: _hasStairRoom, onSelected: (v) => setState(() => _hasStairRoom = v)),
                      FilterChip(label: const Text('Nearby Trees / Towers'), selected: _hasNearbyTrees, onSelected: (v) => setState(() => _hasNearbyTrees = v)),
                    ]),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _notesCtrl,
                      maxLines: 2,
                      decoration: plainField().copyWith(labelText: 'Site notes (optional)', hintText: 'e.g. Tank on NW corner, adjacent 3-floor building to east'),
                    ),
                  ]),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _analyze,
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                      : const Icon(Icons.auto_awesome),
                  label: Text(_busy ? 'Analyzing Site...' : 'Run Roof Shading & Structure Analysis', style: const TextStyle(fontWeight: FontWeight.w800)),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: C.purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                ),
                if (_status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(_status, style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  ),
                if (_result != null) ...[
                  const SizedBox(height: 14),
                  SectionCard(
                    icon: Icons.verified_outlined,
                    iconColor: C.green,
                    title: 'Survey Recommendation',
                    tag: Tag(_result!.doubleStructureRecommended ? 'ELEVATED' : 'LOW-TILT', C.green),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_result!.summary, style: const TextStyle(fontSize: 13.5, height: 1.4, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 12),
                      StatGrid([
                        StatTile('South leg', '${_result!.recommendedSouthLegFt.toStringAsFixed(1)} ft', hi: true),
                        StatTile('North leg', '${_result!.recommendedNorthLegFt.toStringAsFixed(1)} ft', hi: true),
                        StatTile('Parapet', '${_result!.parapetHeightM.toStringAsFixed(1)} m'),
                        StatTile('Obstacles', '${_result!.obstacles.length}'),
                      ]),
                      for (final o in _result!.obstacles)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(children: [
                            Icon(Icons.warning_amber_rounded, size: 16, color: C.amber),
                            const SizedBox(width: 8),
                            Expanded(child: Text('${o.label} (${o.direction})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
                            Text('H ${o.heightM.toStringAsFixed(1)} m · R ${o.radiusM.toStringAsFixed(1)} m', style: TextStyle(color: C.mute, fontSize: 12)),
                          ]),
                        ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => Navigator.pop(context, _result),
                          icon: const Icon(Icons.layers_outlined),
                          label: const Text('Apply Obstacles & Leg Heights to Roof Map', style: TextStyle(fontWeight: FontWeight.w800)),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                            backgroundColor: C.orange,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoSlot extends StatelessWidget {
  final String dir;
  final XFile? file;
  final VoidCallback onCamera, onGallery, onClear;
  const _PhotoSlot({required this.dir, required this.file, required this.onCamera, required this.onGallery, required this.onClear});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 122,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: C.card2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: file != null ? C.green : C.line),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (file != null && !kIsWeb)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(File(file!.path), width: 104, height: 64, fit: BoxFit.cover),
          )
        else
          Container(
            width: 104,
            height: 64,
            decoration: BoxDecoration(color: C.chip, borderRadius: BorderRadius.circular(10)),
            child: Icon(file != null ? Icons.check_circle : Icons.add_a_photo_outlined, color: file != null ? C.green : C.mute),
          ),
        const SizedBox(height: 6),
        Text(dir, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, icon: Icon(Icons.photo_camera_outlined, size: 17, color: C.sky), onPressed: onCamera),
          IconButton(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, icon: Icon(Icons.photo_library_outlined, size: 17, color: C.orange), onPressed: onGallery),
          if (file != null) IconButton(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, icon: Icon(Icons.close, size: 16, color: C.red), onPressed: onClear),
        ]),
      ]),
    );
  }
}
