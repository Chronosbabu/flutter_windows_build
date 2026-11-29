import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../frais_scolaires.dart';
import '../services/appel_audio_ecole.dart';

const Color _kFond = Color(0xFF0B3B36);
const Color _kFond2 = Color(0xFF075E54);
const Color _kRouge = Color(0xFFE53935);

/// Lance l'appel vers le parent d'un élève (vérifie d'abord qu'il a un
/// téléphone joignable), puis affiche l'écran d'appel.
Future<void> appelerParent(
  BuildContext context, {
  required FraisScolaires fraisScolaires,
  required String studentId,
  required String nomEleve,
  String classe = '',
}) async {
  final code = fraisScolaires.schoolCode;
  if (code == null || code.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Code école manquant : sauvegardez d'abord sur le "
            'serveur (Paramètres).')));
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  final n = await AppelAudioEcole.telephonesDuParent(serverUrl, code, studentId);
  if (n == 0) {
    messenger.showSnackBar(const SnackBar(
      duration: Duration(seconds: 6),
      content: Text("Ce parent ne peut pas encore être appelé : il doit "
          "installer l'application Parents et y ajouter son enfant."),
    ));
    return;
  }
  await nav.push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => AppelAudioScreen(
      schoolCode: code,
      studentId: studentId,
      nomEleve: nomEleve,
      classe: classe,
      callerName: fraisScolaires.config.schoolName,
    ),
  ));
}

class AppelAudioScreen extends StatefulWidget {
  const AppelAudioScreen({
    super.key,
    required this.schoolCode,
    required this.studentId,
    required this.nomEleve,
    this.classe = '',
    this.callerName = '',
  });

  final String schoolCode;
  final String studentId;
  final String nomEleve;
  final String classe;
  final String callerName;

  @override
  State<AppelAudioScreen> createState() => _AppelAudioScreenState();
}

class _AppelAudioScreenState extends State<AppelAudioScreen>
    with SingleTickerProviderStateMixin {
  late final AppelAudioEcole _appel;
  late final AnimationController _pulse;
  Timer? _horloge;
  bool _fermetureProgrammee = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1400))
      ..repeat();
    _appel = AppelAudioEcole(
      serverUrl: serverUrl,
      schoolCode: widget.schoolCode,
      studentId: widget.studentId,
      callerName: widget.callerName,
    )..addListener(_surChangement);
    _horloge = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _appel.etat == EtatAppel.enCours) setState(() {});
    });
    _appel.demarrer();
  }

  void _surChangement() {
    if (!mounted) return;
    setState(() {});
    if (_appel.etat == EtatAppel.termine && !_fermetureProgrammee) {
      _fermetureProgrammee = true;
      _pulse.stop();
      Future.delayed(const Duration(milliseconds: 2200), () {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  @override
  void dispose() {
    _horloge?.cancel();
    _pulse.dispose();
    _appel.removeListener(_surChangement);
    _appel.dispose();
    super.dispose();
  }

  String _texteEtat() {
    switch (_appel.etat) {
      case EtatAppel.preparation:
        return 'Préparation de l\'appel…';
      case EtatAppel.sonnerie:
        return _appel.telephonesSonnes > 1
            ? 'Sonnerie… (${_appel.telephonesSonnes} téléphones)'
            : 'Sonnerie…';
      case EtatAppel.connexion:
        return 'Connexion…';
      case EtatAppel.enCours:
        final d = _appel.duree;
        final h = d.inHours;
        final m = (d.inMinutes % 60).toString().padLeft(2, '0');
        final s = (d.inSeconds % 60).toString().padLeft(2, '0');
        return h > 0 ? '$h:$m:$s' : '$m:$s';
      case EtatAppel.reconnexion:
        return 'Reconnexion…';
      case EtatAppel.termine:
        return _appel.messageFin;
    }
  }

  Widget _qualite() {
    if (_appel.etat != EtatAppel.enCours) return const SizedBox(height: 24);
    final (IconData icon, String txt, Color col) = switch (_appel.qualite) {
      QualiteAppel.bonne => (Icons.signal_cellular_alt, 'Bonne connexion',
          Colors.lightGreenAccent),
      QualiteAppel.moyenne => (Icons.signal_cellular_alt_2_bar,
          'Connexion moyenne', Colors.amberAccent),
      QualiteAppel.faible => (Icons.signal_cellular_alt_1_bar,
          'Connexion faible', Colors.orangeAccent),
      QualiteAppel.inconnue =>
        (Icons.signal_cellular_alt, 'Connexion…', Colors.white54),
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 16, color: col),
      const SizedBox(width: 6),
      Text(txt, style: TextStyle(color: col, fontSize: 13)),
    ]);
  }

  Future<bool> _confirmerQuitter() async {
    if (_appel.etat == EtatAppel.termine) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Raccrocher ?"),
        content: const Text("Quitter cet écran termine l'appel."),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Continuer')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _kRouge),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Raccrocher')),
        ],
      ),
    );
    if (ok == true) await _appel.raccrocher();
    return ok == true;
  }

  String _initiales(String s) {
    final p = s.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty);
    return p.take(2).map((e) => e[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final fini = _appel.etat == EtatAppel.termine;
    final sonne = _appel.etat == EtatAppel.sonnerie ||
        _appel.etat == EtatAppel.preparation ||
        _appel.etat == EtatAppel.connexion;
    return PopScope(
      canPop: fini,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _confirmerQuitter() && mounted) nav.pop();
      },
      child: Scaffold(
        body: Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_kFond2, _kFond],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 28),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.lock, size: 13, color: Colors.white54),
                  const SizedBox(width: 5),
                  Text('Appel audio EduPay',
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 13)),
                ]),
                const SizedBox(height: 18),
                Text('Parent de ${widget.nomEleve}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w600)),
                if (widget.classe.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(widget.classe,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 15)),
                  ),
                const SizedBox(height: 10),
                Text(_texteEtat(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: fini ? Colors.white : Colors.white70,
                        fontSize: 17,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                const SizedBox(height: 8),
                _qualite(),
                const Spacer(),
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, child) {
                    final t = sonne ? _pulse.value : 0.0;
                    return Stack(alignment: Alignment.center, children: [
                      if (sonne)
                        Container(
                          width: 150 + 70 * t,
                          height: 150 + 70 * t,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white
                                .withValues(alpha: 0.12 * (1 - t)),
                          ),
                        ),
                      child!,
                    ]);
                  },
                  child: CircleAvatar(
                    radius: 70,
                    backgroundColor: Colors.white24,
                    child: Text(_initiales(widget.nomEleve),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 44,
                            fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(height: 18),
                if (_appel.parentMicroCoupe && !fini)
                  const Text('🔇 Le parent a coupé son micro',
                      style: TextStyle(color: Colors.white70)),
                if (_appel.etat == EtatAppel.reconnexion)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                        'Le réseau a changé, l\'appel reprend tout seul…',
                        style: TextStyle(color: Colors.amberAccent)),
                  ),
                const Spacer(),
                if (!fini)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 44),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _Bouton(
                          icon: _appel.microCoupe ? Icons.mic_off : Icons.mic,
                          label: _appel.microCoupe ? 'Micro coupé' : 'Micro',
                          actif: _appel.microCoupe,
                          onTap: _appel.basculerMicro,
                        ),
                        _Bouton(
                          icon: Icons.call_end,
                          label: 'Raccrocher',
                          couleur: _kRouge,
                          grand: true,
                          onTap: () => _appel.raccrocher(),
                        ),
                      ],
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(bottom: 60),
                    child: Icon(Icons.call_end, color: Colors.white38, size: 40),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bouton extends StatelessWidget {
  const _Bouton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.couleur,
    this.actif = false,
    this.grand = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? couleur;
  final bool actif;
  final bool grand;

  @override
  Widget build(BuildContext context) {
    final taille = grand ? 72.0 : 60.0;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Material(
        color: couleur ?? (actif ? Colors.white : Colors.white24),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: taille,
            height: taille,
            child: Icon(icon,
                size: grand ? 34 : 28,
                color: actif && couleur == null ? _kFond : Colors.white),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)),
    ]);
  }
}

// ======================================================================
// JOURNAL DES APPELS
// ======================================================================
class JournalAppelsScreen extends StatefulWidget {
  const JournalAppelsScreen(
      {super.key, required this.fraisScolaires, this.studentId});

  final FraisScolaires fraisScolaires;
  final String? studentId;

  @override
  State<JournalAppelsScreen> createState() => _JournalAppelsScreenState();
}

class _JournalAppelsScreenState extends State<JournalAppelsScreen> {
  List<Map<String, dynamic>> _appels = [];
  bool _chargement = true;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final code = widget.fraisScolaires.schoolCode ?? '';
      final uri = Uri.parse('$serverUrl/school/call/history').replace(
          queryParameters: {
            'school_code': code,
            if (widget.studentId != null) 'student_id': widget.studentId!,
          });
      final r = await http.get(uri).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw 'Statut ${r.statusCode}';
      final d = json.decode(r.body) as Map;
      _appels = (d['calls'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (e) {
      _erreur = 'Impossible de charger le journal : $e';
    }
    if (mounted) setState(() => _chargement = false);
  }

  String _date(String? iso) {
    if (iso == null) return '';
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  String _duree(int s) {
    if (s <= 0) return '';
    final m = s ~/ 60, r = s % 60;
    return m > 0 ? '$m min ${r.toString().padLeft(2, '0')} s' : '$r s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Journal des appels'),
        actions: [
          IconButton(
              onPressed: _chargement ? null : _charger,
              icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
              ? Center(child: Text(_erreur!))
              : _appels.isEmpty
                  ? const Center(child: Text('Aucun appel pour le moment.'))
                  : ListView.separated(
                      itemCount: _appels.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final a = _appels[i];
                        final repondu = a['answered_at'] != null;
                        final duree =
                            _duree((a['duration_sec'] as num?)?.toInt() ?? 0);
                        return ListTile(
                          leading: Icon(
                            repondu ? Icons.call_made : Icons.call_missed_outgoing,
                            color: repondu ? Colors.green : Colors.red,
                          ),
                          title: Text(
                              'Parent de ${a['student_name'] ?? a['student_id']}'),
                          subtitle: Text([
                            _date(a['created_at'] as String?),
                            a['end_label'] ?? '',
                            if (duree.isNotEmpty) duree,
                          ].where((e) => e.toString().isNotEmpty).join(' • ')),
                          trailing: Text((a['classe'] ?? '').toString()),
                        );
                      },
                    ),
    );
  }
}
