// ====================================================================
// 📝 PAGE « EXAMENS » DE L'ÉCOLE
// --------------------------------------------------------------------
// * Examens reçus : les épreuves envoyées par les enseignants depuis
//   l'application « EduPay Enseignant ». L'école les ouvre, les imprime
//   directement, les enregistre en PDF (une ou plusieurs à la fois), ou les
//   renvoie à l'enseignant avec une remarque.
// * Enseignants : l'école crée les comptes des enseignants et leur donne
//   leurs classes et matières :
//     - primaire : un titulaire par classe → « Toutes les matières » ;
//     - secondaire : plusieurs professeurs par classe, chacun avec ses
//       matières (un professeur peut avoir plusieurs classes).
//   Chaque enseignant reçoit un code à 6 caractères pour se connecter.
// ====================================================================

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../frais_scolaires.dart';
import '../services/examens/examen.dart';
import '../services/examens/examen_pdf.dart';
import '../services/examens/examens_api.dart';

const _matieresProposees = [
  'Français', 'Mathématiques', 'Anglais', 'Physique', 'Chimie', 'Biologie',
  'Géographie', 'Histoire', 'Éducation civique et morale', 'Religion',
  'Informatique', 'Technologie', 'Dessin', 'Musique', 'Éducation physique',
  'Algèbre', 'Géométrie', 'Trigonométrie', 'Statistiques', 'Économie',
  'Comptabilité', 'Philosophie', 'Latin', 'Langue congolaise', 'Sciences',
  'Éveil scientifique', 'Calcul', 'Lecture', 'Écriture', 'Dictée',
  'Rédaction', 'Grammaire', 'Conjugaison', 'Vocabulaire', 'Orthographe',
];

String _libelleStatut(String s) => switch (s) {
      'nouveau' => 'Nouveau',
      'vu' => 'Ouvert',
      'imprime' => 'Imprimé',
      'a_corriger' => 'Renvoyé pour correction',
      _ => s,
    };

Color _couleurStatut(String s) => switch (s) {
      'nouveau' => Colors.red.shade600,
      'vu' => Colors.blue.shade600,
      'imprime' => Colors.green.shade700,
      'a_corriger' => Colors.orange.shade800,
      _ => Colors.grey,
    };

String _dateCourte(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  String deux(int v) => v.toString().padLeft(2, '0');
  return '${deux(d.day)}/${deux(d.month)}/${d.year} ${deux(d.hour)}:${deux(d.minute)}';
}

/// Enregistre un PDF (dossier Téléchargements, sinon boîte « Enregistrer ») et
/// l'ouvre. Renvoie le chemin.
Future<String?> enregistrerPdfExamen(Uint8List bytes, String nom) async {
  final propre = nom.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
  final dossier = await getDownloadsDirectory();
  if (dossier != null) {
    final f = File('${dossier.path}/$propre.pdf');
    await f.writeAsBytes(bytes);
    await OpenFile.open(f.path);
    return f.path;
  }
  final loc = await getSaveLocation(
    suggestedName: '$propre.pdf',
    acceptedTypeGroups: [
      const XTypeGroup(label: 'PDF', extensions: ['pdf'])
    ],
  );
  if (loc == null) return null;
  await File(loc.path).writeAsBytes(bytes);
  await OpenFile.open(loc.path);
  return loc.path;
}

class ExamensScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const ExamensScreen({super.key, required this.fraisScolaires});

  @override
  State<ExamensScreen> createState() => _ExamensScreenState();
}

class _ExamensScreenState extends State<ExamensScreen> {
  late final ExamensApi _api =
      ExamensApi((widget.fraisScolaires.schoolCode ?? '').trim());
  List<Map<String, dynamic>> _examens = [];
  List<Enseignant> _enseignants = [];
  bool _chargement = true;
  String? _erreur;
  Timer? _timer;

  // filtres
  String _filtreStatut = 'tous';
  String? _filtreClasse;
  String _recherche = '';
  final Set<String> _selection = {};
  bool _travail = false;

  @override
  void initState() {
    super.initState();
    _charger();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_travail) _charger(silencieux: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _charger({bool silencieux = false}) async {
    if (_api.codeEcole.isEmpty) {
      setState(() {
        _chargement = false;
        _erreur = 'Cette école n\'est pas encore reliée au serveur EduPay.';
      });
      return;
    }
    if (!silencieux) setState(() => _chargement = true);
    try {
      final r = await Future.wait([_api.examens(), _api.enseignants()]);
      if (!mounted) return;
      setState(() {
        _examens = r[0] as List<Map<String, dynamic>>;
        _enseignants = r[1] as List<Enseignant>;
        _erreur = null;
        _selection.removeWhere((id) => !_examens.any((e) => e['id'] == id));
      });
    } on ErreurExamens catch (e) {
      if (mounted && !silencieux) setState(() => _erreur = e.message);
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  void _message(String m, {bool erreur = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: erreur ? Colors.red.shade700 : null,
      ));
  }

  // ------------------------------------------------------------------
  // Classes de l'école (pour les affectations)
  // ------------------------------------------------------------------
  List<(String, String)> get _classesEcole {
    final fs = widget.fraisScolaires;
    final vues = <String>{};
    final out = <(String, String)>[];
    void ajouter(String classe, String section) {
      final c = classe.trim();
      if (c.isEmpty) return;
      final cle = '${c.toLowerCase()}|${section.toLowerCase()}';
      if (vues.add(cle)) out.add((c, section));
    }

    for (final section in fs.config.sections) {
      for (final numero in fs.config.classesBySection[section] ?? <String>[]) {
        final subs = fs.getSubClassesFor(section, numero);
        if (subs.isEmpty) {
          ajouter(numero, section);
        } else {
          for (final s in subs) {
            ajouter(fs.buildFullClasseName(numero, s), section);
          }
        }
      }
    }
    for (final e in fs.currentData.eleves) {
      ajouter(e.classe, e.section);
    }
    // Une même classe dans deux sections (ex. « 1ère » en primaire et en
    // secondaire) : on précise la section dans le nom.
    final compte = <String, int>{};
    for (final c in out) {
      compte[c.$1.toLowerCase()] = (compte[c.$1.toLowerCase()] ?? 0) + 1;
    }
    return [
      for (final c in out)
        ((compte[c.$1.toLowerCase()] ?? 0) > 1 ? '${c.$1} (${c.$2})' : c.$1,
            c.$2)
    ];
  }

  // ------------------------------------------------------------------
  // Examens
  // ------------------------------------------------------------------
  List<Map<String, dynamic>> get _examensFiltres {
    final q = _recherche.trim().toLowerCase();
    return _examens.where((e) {
      if (_filtreStatut != 'tous' && e['statut'] != _filtreStatut) return false;
      if (_filtreClasse != null && e['classe'] != _filtreClasse) return false;
      if (q.isNotEmpty) {
        final t = '${e['matiere']} ${e['classe']} ${e['teacher_nom']} '
                '${e['titre']}'
            .toLowerCase();
        if (!t.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _ouvrir(Map<String, dynamic> resume) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _ApercuExamenEcole(api: _api, resume: resume),
      ),
    );
    _charger(silencieux: true);
  }

  Future<List<Examen>> _telechargerSelection() async {
    final ids = _examensFiltres
        .where((e) => _selection.contains(e['id']))
        .map((e) => '${e['id']}')
        .toList();
    final out = <Examen>[];
    for (final id in ids) {
      out.add(await _api.examen(id));
    }
    return out;
  }

  Future<void> _actionGroupee({required bool imprimer}) async {
    if (_selection.isEmpty) return;
    setState(() => _travail = true);
    try {
      final examens = await _telechargerSelection();
      final bytes = await ExamenPdf.genererPlusieurs(examens);
      if (imprimer) {
        final ok = await Printing.layoutPdf(
          onLayout: (_) async => bytes,
          name: 'Examens (${examens.length})',
        );
        if (ok) {
          await _marquerImprimes(examens);
        }
      } else {
        final chemin = await enregistrerPdfExamen(bytes,
            'Examens_${DateTime.now().toString().substring(0, 10)}_${examens.length}');
        if (chemin != null && mounted) _message('PDF enregistré : $chemin');
      }
      setState(() => _selection.clear());
    } on ErreurExamens catch (e) {
      _message(e.message, erreur: true);
    } catch (e) {
      _message('Erreur : $e', erreur: true);
    } finally {
      if (mounted) setState(() => _travail = false);
      _charger(silencieux: true);
    }
  }

  Future<void> _marquerImprimes(List<Examen> examens) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Impression terminée ?'),
        content: Text('Marquer ${examens.length} examen(s) comme imprimé(s) ? '
            'Les enseignants le verront dans leur application.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Pas encore')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Oui, imprimé')),
        ],
      ),
    );
    if (ok != true) return;
    for (final e in examens) {
      if (e.id != null) await _api.statut(e.id!, 'imprime');
    }
  }

  Widget _ongletExamens() {
    final liste = _examensFiltres;
    final classes = {for (final e in _examens) '${e['classe']}'}.toList()..sort();
    final nouveaux = _examens.where((e) => e['statut'] == 'nouveau').length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Matière, classe, enseignant…',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _recherche = v),
                ),
              ),
              DropdownButton<String?>(
                value: _filtreClasse,
                hint: const Text('Toutes les classes'),
                items: [
                  const DropdownMenuItem(
                      value: null, child: Text('Toutes les classes')),
                  for (final c in classes)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => _filtreClasse = v),
              ),
              for (final s in const ['tous', 'nouveau', 'vu', 'a_corriger', 'imprime'])
                ChoiceChip(
                  label: Text(s == 'tous'
                      ? 'Tous (${_examens.length})'
                      : s == 'nouveau'
                          ? 'Nouveaux ($nouveaux)'
                          : _libelleStatut(s)),
                  selected: _filtreStatut == s,
                  onSelected: (_) => setState(() => _filtreStatut = s),
                ),
            ],
          ),
        ),
        if (liste.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Checkbox(
                  value: _selection.length == liste.length
                      ? true
                      : _selection.isEmpty
                          ? false
                          : null,
                  tristate: true,
                  onChanged: (_) => setState(() {
                    if (_selection.length == liste.length) {
                      _selection.clear();
                    } else {
                      _selection
                        ..clear()
                        ..addAll(liste.map((e) => '${e['id']}'));
                    }
                  }),
                ),
                Text(_selection.isEmpty
                    ? 'Tout sélectionner'
                    : '${_selection.length} sélectionné(s)'),
                const Spacer(),
                if (_travail)
                  const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                FilledButton.icon(
                  onPressed: _selection.isEmpty || _travail
                      ? null
                      : () => _actionGroupee(imprimer: true),
                  icon: const Icon(Icons.print),
                  label: const Text('Imprimer la sélection'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _selection.isEmpty || _travail
                      ? null
                      : () => _actionGroupee(imprimer: false),
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('Un seul PDF'),
                ),
              ],
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: liste.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      _examens.isEmpty
                          ? 'Aucun examen reçu pour le moment.\n\n'
                              'Créez d\'abord vos enseignants (onglet « Enseignants ») '
                              'et donnez-leur leur code. Ils installent '
                              'l\'application « EduPay Enseignant », composent '
                              'leurs examens sur le téléphone et les envoient ici.'
                          : 'Aucun examen ne correspond aux filtres.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 24),
                  itemCount: liste.length,
                  itemBuilder: (ctx, i) {
                    final e = liste[i];
                    final id = '${e['id']}';
                    final statut = '${e['statut']}';
                    return Card(
                      child: ListTile(
                        leading: Checkbox(
                          value: _selection.contains(id),
                          onChanged: (v) => setState(() => v == true
                              ? _selection.add(id)
                              : _selection.remove(id)),
                        ),
                        title: Text('${e['matiere']} — ${e['classe']}',
                            style: TextStyle(
                                fontWeight: statut == 'nouveau'
                                    ? FontWeight.bold
                                    : FontWeight.w600)),
                        subtitle: Text(
                          '${e['teacher_nom']}'
                          '${'${e['titre']}'.isNotEmpty ? '  •  ${e['titre']}' : ''}\n'
                          '${e['nb_questions']} question(s)  •  /${formatPoints((e['total_points'] as num? ?? 0).toDouble())}'
                          '  •  reçu le ${_dateCourte('${e['envoye_at']}')}'
                          '${(e['version'] as num? ?? 1) > 1 ? '  •  version ${e['version']}' : ''}',
                        ),
                        isThreeLine: true,
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            border: Border.all(color: _couleurStatut(statut)),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(_libelleStatut(statut),
                              style: TextStyle(
                                  color: _couleurStatut(statut),
                                  fontWeight: FontWeight.w600)),
                        ),
                        onTap: () => _ouvrir(e),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------
  // Enseignants
  // ------------------------------------------------------------------
  Future<void> _editerEnseignant([Enseignant? existant]) async {
    final res = await Navigator.push<Enseignant>(
      context,
      MaterialPageRoute(
        builder: (_) => _EditionEnseignant(
          enseignant: existant,
          classes: _classesEcole,
        ),
      ),
    );
    if (res == null || !mounted) return;
    try {
      final (ens, code) = await _api.enregistrerEnseignant(
          res, widget.fraisScolaires.config.schoolName);
      if (code != null && mounted) await _montrerCode(ens, code);
      _charger(silencieux: true);
      if (code == null) _message('Enseignant mis à jour.');
    } on ErreurExamens catch (e) {
      _message(e.message, erreur: true);
    }
  }

  Future<void> _montrerCode(Enseignant e, String code) async {
    final codeEcole = _api.codeEcole.toUpperCase();
    final texte = 'Application EduPay Enseignant\n'
        'Code de l\'école : $codeEcole\n'
        'Votre code enseignant : $code\n'
        '(${e.nom})';
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('Code de ${e.nom}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                  'Donnez ces deux codes à l\'enseignant. Il les tape dans '
                  'l\'application « EduPay Enseignant » sur son téléphone.'),
              const SizedBox(height: 16),
              _ligneCode('Code de l\'école', codeEcole),
              const SizedBox(height: 10),
              _ligneCode('Code enseignant', code),
              const SizedBox(height: 14),
              Text(
                'Notez-le maintenant : pour des raisons de sécurité, ce code ne '
                'pourra plus être affiché. En cas de perte, utilisez « Nouveau '
                'code » (l\'ancien ne marchera plus).',
                style: TextStyle(fontSize: 12, color: Colors.red.shade700),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: texte));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Copié : vous pouvez le coller dans un SMS '
                      'ou WhatsApp.')));
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copier le message'),
          ),
          FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('C\'est noté')),
        ],
      ),
    );
  }

  Widget _ligneCode(String label, String code) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.indigo.shade50,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            SelectableText(code,
                style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 4,
                    fontFamily: 'monospace')),
          ],
        ),
      );

  Future<void> _nouveauCode(Enseignant e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Nouveau code pour ${e.nom} ?'),
        content: const Text(
            'L\'ancien code ne marchera plus et les téléphones déjà connectés '
            'avec ce compte seront déconnectés.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Nouveau code')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final code = await _api.nouveauCode(e.id);
      if (mounted) await _montrerCode(e, code);
      _charger(silencieux: true);
    } on ErreurExamens catch (err) {
      _message(err.message, erreur: true);
    }
  }

  Future<void> _supprimerEnseignant(Enseignant e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Retirer ${e.nom} ?'),
        content: const Text(
            'Il ne pourra plus se connecter ni envoyer d\'examens. Les examens '
            'déjà reçus restent dans la liste.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.supprimerEnseignant(e.id);
      _charger(silencieux: true);
    } on ErreurExamens catch (err) {
      _message(err.message, erreur: true);
    }
  }

  Widget _ongletEnseignants() {
    final enseignants = [..._enseignants]
      ..sort((a, b) => a.nom.toLowerCase().compareTo(b.nom.toLowerCase()));
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        Card(
          color: Colors.indigo.shade50,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Comment ça marche',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 6),
                const Text(
                  '1. Ajoutez chaque enseignant et donnez-lui ses classes.\n'
                  '   • Primaire : une classe, « Toutes les matières » (le titulaire).\n'
                  '   • Secondaire : une ligne par classe, avec SES matières. '
                  'Plusieurs professeurs peuvent avoir la même classe.\n'
                  '2. Donnez-lui le code affiché (code de l\'école + code enseignant).\n'
                  '3. Il installe « EduPay Enseignant », compose l\'examen sur son '
                  'téléphone et l\'envoie : il arrive dans « Examens reçus ».',
                ),
                const SizedBox(height: 8),
                Text('Code de l\'école : ${_api.codeEcole.toUpperCase()}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: () => _editerEnseignant(),
            icon: const Icon(Icons.person_add),
            label: const Text('Ajouter un enseignant'),
          ),
        ),
        const SizedBox(height: 8),
        if (enseignants.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Aucun enseignant pour le moment.',
                textAlign: TextAlign.center),
          ),
        for (final e in enseignants)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.person, color: Colors.indigo),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          e.nom + (e.telephone.isNotEmpty ? '  •  ${e.telephone}' : ''),
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ),
                      Text(
                        e.derniereConnexion.isEmpty
                            ? 'Jamais connecté'
                            : 'Connecté le ${_dateCourte(e.derniereConnexion)}',
                        style: TextStyle(
                            fontSize: 12,
                            color: e.derniereConnexion.isEmpty
                                ? Colors.orange.shade800
                                : Colors.green.shade700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (final a in e.affectations)
                    Padding(
                      padding: const EdgeInsets.only(left: 32, bottom: 2),
                      child: Text('• ${a.classe} : ${a.matieresLabel}'),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        onPressed: () => _editerEnseignant(e),
                        icon: const Icon(Icons.edit),
                        label: const Text('Modifier'),
                      ),
                      TextButton.icon(
                        onPressed: () => _nouveauCode(e),
                        icon: const Icon(Icons.key),
                        label: const Text('Nouveau code'),
                      ),
                      TextButton.icon(
                        onPressed: () => _supprimerEnseignant(e),
                        icon: Icon(Icons.person_remove,
                            color: Colors.red.shade700),
                        label: Text('Retirer',
                            style: TextStyle(color: Colors.red.shade700)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final nouveaux = _examens.where((e) => e['statut'] == 'nouveau').length;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Examens'),
          actions: [
            IconButton(
              tooltip: 'Actualiser',
              icon: const Icon(Icons.refresh),
              onPressed: _charger,
            ),
          ],
          bottom: TabBar(tabs: [
            Tab(
              icon: Badge(
                isLabelVisible: nouveaux > 0,
                label: Text('$nouveaux'),
                child: const Icon(Icons.inbox),
              ),
              text: 'Examens reçus',
            ),
            Tab(
              icon: const Icon(Icons.groups),
              text: 'Enseignants (${_enseignants.length})',
            ),
          ]),
        ),
        body: Column(
          children: [
            if (_chargement) const LinearProgressIndicator(minHeight: 2),
            if (_erreur != null)
              MaterialBanner(
                backgroundColor: Colors.red.shade50,
                content: Text(_erreur!),
                actions: [
                  TextButton(
                      onPressed: _charger, child: const Text('Réessayer')),
                ],
              ),
            Expanded(
              child: TabBarView(children: [
                _ongletExamens(),
                _ongletEnseignants(),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

// ====================================================================
// Aperçu d'un examen reçu : imprimer, PDF, renvoyer, supprimer
// ====================================================================
class _ApercuExamenEcole extends StatefulWidget {
  final ExamensApi api;
  final Map<String, dynamic> resume;
  const _ApercuExamenEcole({required this.api, required this.resume});

  @override
  State<_ApercuExamenEcole> createState() => _ApercuExamenEcoleState();
}

class _ApercuExamenEcoleState extends State<_ApercuExamenEcole> {
  Examen? _examen;
  Uint8List? _pdf;
  String? _erreur;

  String get _nomFichier {
    final e = _examen!;
    return '${e.matiere}_${e.classe}_${e.enseignant}'
        .replaceAll(RegExp(r'\s+'), '_');
  }

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final e = await widget.api.examen('${widget.resume['id']}');
      final pdf = await ExamenPdf.generer(e);
      if (!mounted) return;
      setState(() {
        _examen = e;
        _pdf = pdf;
      });
    } on ErreurExamens catch (e) {
      if (mounted) setState(() => _erreur = e.message);
    } catch (e) {
      if (mounted) setState(() => _erreur = 'Impossible de préparer l\'examen : $e');
    }
  }

  void _message(String m, {bool erreur = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(m),
      backgroundColor: erreur ? Colors.red.shade700 : null,
    ));
  }

  Future<void> _imprimer() async {
    final ok = await Printing.layoutPdf(
        onLayout: (_) async => _pdf!, name: _nomFichier);
    if (!ok || !mounted) return;
    final marquer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Impression terminée ?'),
        content: const Text(
            'Marquer cet examen comme imprimé ? L\'enseignant le verra.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Pas encore')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Oui, imprimé')),
        ],
      ),
    );
    if (marquer == true) await _statut('imprime');
  }

  Future<void> _statut(String statut, {String remarque = ''}) async {
    try {
      await widget.api
          .statut('${widget.resume['id']}', statut, remarque: remarque);
      if (!mounted) return;
      _message(statut == 'imprime'
          ? 'Marqué comme imprimé.'
          : 'Renvoyé à l\'enseignant avec votre remarque.');
      if (statut == 'a_corriger') Navigator.pop(context);
    } on ErreurExamens catch (e) {
      _message(e.message, erreur: true);
    }
  }

  Future<void> _renvoyer() async {
    final ctrl = TextEditingController();
    final remarque = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renvoyer à l\'enseignant'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Ce qu\'il faut corriger',
              hintText: 'Ex. Ajoutez le barème de la question 3.',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Renvoyer')),
        ],
      ),
    );
    if (remarque == null || remarque.isEmpty) return;
    await _statut('a_corriger', remarque: remarque);
  }

  Future<void> _supprimer() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer cet examen ?'),
        content: const Text('Il disparaîtra aussi chez l\'enseignant.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.supprimer('${widget.resume['id']}');
      if (mounted) Navigator.pop(context);
    } on ErreurExamens catch (e) {
      _message(e.message, erreur: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.resume;
    final pret = _pdf != null;
    return Scaffold(
      appBar: AppBar(
        title: Text('${r['matiere']} — ${r['classe']}  (${r['teacher_nom']})'),
        actions: [
          if (pret) ...[
            FilledButton.icon(
              onPressed: _imprimer,
              icon: const Icon(Icons.print),
              label: const Text('Imprimer'),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final chemin = await enregistrerPdfExamen(_pdf!, _nomFichier);
                if (chemin != null && mounted) {
                  _message('PDF enregistré : $chemin');
                }
              },
              icon: const Icon(Icons.picture_as_pdf),
              label: const Text('Enregistrer en PDF'),
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'imprime') _statut('imprime');
                if (v == 'renvoyer') _renvoyer();
                if (v == 'supprimer') _supprimer();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                    value: 'imprime', child: Text('Marquer comme imprimé')),
                PopupMenuItem(
                    value: 'renvoyer',
                    child: Text('Renvoyer à l\'enseignant (à corriger)')),
                PopupMenuItem(value: 'supprimer', child: Text('Supprimer')),
              ],
            ),
          ],
        ],
      ),
      body: _erreur != null
          ? Center(child: Text(_erreur!))
          : !pret
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    if (_examen!.dejaImprime)
                      MaterialBanner(
                        backgroundColor: Colors.orange.shade50,
                        content: const Text(
                            'Attention : l\'enseignant a modifié cet examen '
                            'APRÈS une première impression. Réimprimez cette '
                            'nouvelle version.'),
                        actions: const [SizedBox()],
                      ),
                    Expanded(
                      child: PdfPreview(
                        build: (_) async => _pdf!,
                        canChangeOrientation: false,
                        canChangePageFormat: false,
                        canDebug: false,
                        useActions: false,
                        maxPageWidth: 820,
                      ),
                    ),
                  ],
                ),
    );
  }
}

// ====================================================================
// Création / modification d'un enseignant
// ====================================================================
class _EditionEnseignant extends StatefulWidget {
  final Enseignant? enseignant;
  final List<(String, String)> classes; // (classe, section)
  const _EditionEnseignant({this.enseignant, required this.classes});

  @override
  State<_EditionEnseignant> createState() => _EditionEnseignantState();
}

class _EditionEnseignantState extends State<_EditionEnseignant> {
  late final _nom = TextEditingController(text: widget.enseignant?.nom ?? '');
  late final _tel =
      TextEditingController(text: widget.enseignant?.telephone ?? '');
  late final List<AffectationEnseignant> _aff = [
    for (final a in widget.enseignant?.affectations ?? <AffectationEnseignant>[])
      AffectationEnseignant(
          classe: a.classe,
          section: a.section,
          toutesMatieres: a.toutesMatieres,
          matieres: [...a.matieres])
  ];

  @override
  void dispose() {
    _nom.dispose();
    _tel.dispose();
    super.dispose();
  }

  bool _estPrimaire(String section) {
    final s = section.toLowerCase();
    return s.contains('primaire') || s.contains('maternelle');
  }

  Future<void> _ajouterClasse() async {
    final dejaPrises = _aff.map((a) => a.classe).toSet();
    final libre = TextEditingController();
    final choix = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Choisir la classe'),
        content: SizedBox(
          width: 420,
          height: 420,
          child: Column(
            children: [
              Expanded(
                child: widget.classes.isEmpty
                    ? const Center(
                        child: Text('Aucune classe enregistrée : tapez-la '
                            'ci-dessous.'))
                    : ListView(
                        children: [
                          for (final c in widget.classes)
                            ListTile(
                              dense: true,
                              enabled: !dejaPrises.contains(c.$1),
                              title: Text(c.$1),
                              subtitle: Text(c.$2),
                              onTap: () => Navigator.pop(ctx, c),
                            ),
                        ],
                      ),
              ),
              TextField(
                controller: libre,
                decoration: InputDecoration(
                  labelText: 'Ou tapez une classe',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.check),
                    onPressed: () {
                      if (libre.text.trim().isNotEmpty) {
                        Navigator.pop(ctx, (libre.text.trim(), ''));
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choix == null) return;
    setState(() => _aff.add(AffectationEnseignant(
          classe: choix.$1,
          section: choix.$2,
          toutesMatieres: _estPrimaire(choix.$2),
        )));
  }

  Future<void> _ajouterMatiere(AffectationEnseignant a) async {
    final ctrl = TextEditingController();
    final m = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Matière en ${a.classe}'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Matière'),
                onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 200,
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final s in _matieresProposees)
                        if (!a.matieres.contains(s))
                          ActionChip(
                            label: Text(s),
                            onPressed: () => Navigator.pop(ctx, s),
                          ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Ajouter')),
        ],
      ),
    );
    if (m == null || m.isEmpty || a.matieres.contains(m)) return;
    setState(() => a.matieres.add(m));
  }

  void _valider() {
    if (_nom.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Écrivez le nom de l\'enseignant.')));
      return;
    }
    if (_aff.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Ajoutez au moins une classe.')));
      return;
    }
    for (final a in _aff) {
      if (!a.toutesMatieres && a.matieres.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('${a.classe} : ajoutez au moins une matière ou '
                'cochez « Toutes les matières ».')));
        return;
      }
    }
    Navigator.pop(
      context,
      Enseignant(
        id: widget.enseignant?.id ?? '',
        nom: _nom.text.trim(),
        telephone: _tel.text.trim(),
        affectations: _aff,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.enseignant == null
            ? 'Nouvel enseignant'
            : 'Modifier ${widget.enseignant!.nom}'),
        actions: [
          FilledButton.icon(
            onPressed: _valider,
            icon: const Icon(Icons.check),
            label: const Text('Enregistrer'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextField(
                controller: _nom,
                autofocus: widget.enseignant == null,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nom complet (tel qu\'il sera imprimé sur l\'examen)',
                  hintText: 'Ex. M. KALONJI MULUMBA Gédéon',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tel,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Téléphone (facultatif)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  const Expanded(
                    child: Text('Classes et matières',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _ajouterClasse,
                    icon: const Icon(Icons.add),
                    label: const Text('Ajouter une classe'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Primaire : cochez « Toutes les matières » (titulaire de la '
                'classe). Secondaire : choisissez les matières que ce professeur '
                'donne dans chaque classe.',
                style: TextStyle(fontSize: 12.5, color: Colors.black54),
              ),
              const SizedBox(height: 8),
              if (_aff.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Aucune classe pour le moment.',
                      textAlign: TextAlign.center),
                ),
              for (final a in _aff)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.class_, color: Colors.indigo),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                a.classe +
                                    (a.section.isNotEmpty
                                        ? '  (${a.section})'
                                        : ''),
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Retirer cette classe',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() => _aff.remove(a)),
                            ),
                          ],
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                              'Toutes les matières (titulaire de la classe)'),
                          value: a.toutesMatieres,
                          onChanged: (v) =>
                              setState(() => a.toutesMatieres = v == true),
                        ),
                        if (!a.toutesMatieres)
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final m in a.matieres)
                                InputChip(
                                  label: Text(m),
                                  onDeleted: () =>
                                      setState(() => a.matieres.remove(m)),
                                ),
                              ActionChip(
                                avatar: const Icon(Icons.add, size: 18),
                                label: const Text('Matière'),
                                onPressed: () => _ajouterMatiere(a),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
