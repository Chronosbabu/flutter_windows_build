// ============================================================================
// ÉCRAN « DOUBLONS SUPPRIMÉS »
// Consultation des copies gardées lors du nettoyage des élèves en double :
// ce qui est resté, les fiches (matricules) supprimées et les paiements
// supprimés ou déplacés. Lecture seule ; rien de tout cela n'est compté
// dans les totaux.
// ============================================================================
import 'package:flutter/material.dart';

import '../frais_scolaires.dart';

class DoublonsSupprimesScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const DoublonsSupprimesScreen({super.key, required this.fraisScolaires});

  @override
  State<DoublonsSupprimesScreen> createState() =>
      _DoublonsSupprimesScreenState();
}

class _DoublonsSupprimesScreenState extends State<DoublonsSupprimesScreen> {
  String _recherche = '';

  List<Map<String, dynamic>> get _entrees {
    final q = _recherche.trim().toLowerCase();
    final l = widget.fraisScolaires.doublonsSupprimes;
    if (q.isEmpty) return l;
    return l.where((d) {
      final texte = [
        d['nom'],
        for (final f in (d['fichesAvant'] as List? ?? const [])) f['id'],
        for (final f in (d['fichesAvant'] as List? ?? const []))
          '${f['nom']} ${f['postNom']} ${f['prenom']}',
      ].join(' ').toLowerCase();
      return texte.contains(q);
    }).toList();
  }

  static String _date(dynamic iso) {
    final d = DateTime.tryParse(iso?.toString() ?? '');
    if (d == null) return iso?.toString() ?? '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} à '
        '${two(d.hour)}:${two(d.minute)}';
  }

  static String _montant(dynamic v) {
    final x = (v as num?)?.toDouble() ?? 0;
    return '${x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(2)} FC';
  }

  static String _nom(Map f) =>
      '${f['nom'] ?? ''} ${f['postNom'] ?? ''} ${f['prenom'] ?? ''}'
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  static double _totalFiche(Map f) {
    final paid = f['paid'];
    if (paid is! Map) return 0;
    return paid.values.fold(0.0, (s, v) => s + ((v as num?)?.toDouble() ?? 0));
  }

  Widget _titre(String t, {Color? couleur}) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Text(t,
            style: TextStyle(fontWeight: FontWeight.bold, color: couleur)),
      );

  Widget _fiche(Map f) {
    final tx = (f['transactions'] as List? ?? const []);
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 4),
      child: Text(
        '• ${f['id']} — ${_nom(f)} (${f['section'] ?? ''} — ${f['classe'] ?? ''})'
        '\n   ${tx.length} paiement(s) : ${_montant(_totalFiche(f))}',
      ),
    );
  }

  Widget _paiement(Map p, {bool deplace = false}) {
    final date = (p['date'] ?? '').toString();
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 4),
      child: Text(
        '• ${p['libelle'] ?? ''} — ${_montant(p['montant'])}'
        '${date.isEmpty ? '' : ' — payé le $date'}'
        '\n   fiche ${p['ficheId'] ?? ''}'
        '${deplace ? ' → passé sur ${p['vers'] ?? ''}' : ''}',
      ),
    );
  }

  Widget _carte(Map<String, dynamic> d) {
    final supprimees = (d['fichesSupprimees'] as List? ?? const []);
    final paiementsSupprimes = (d['paiementsSupprimes'] as List? ?? const []);
    final deplaces = (d['paiementsDeplaces'] as List? ?? const []);
    final resultat = (d['resultat'] as List? ?? const []);
    final totalSupprime = paiementsSupprimes.fold<double>(
        0, (s, p) => s + (((p as Map)['montant'] as num?)?.toDouble() ?? 0));
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        leading: const Icon(Icons.content_copy, color: Colors.blueGrey),
        title: Text('${d['nom'] ?? ''}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          '${_date(d['date'])} — année ${d['annee'] ?? ''}\n'
          '${supprimees.length} fiche(s) et ${paiementsSupprimes.length} '
          'paiement(s) supprimé(s) (${_montant(totalSupprime)})',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _titre('Ce qui est resté', couleur: Colors.green.shade800),
          for (final f in resultat) _fiche(f as Map),
          _titre('Fiches (matricules) supprimées',
              couleur: Colors.red.shade700),
          if (supprimees.isEmpty)
            const Padding(
                padding: EdgeInsets.only(left: 8), child: Text('Aucune')),
          for (final f in supprimees) _fiche(f as Map),
          _titre('Paiements supprimés', couleur: Colors.red.shade700),
          if (paiementsSupprimes.isEmpty)
            const Padding(
                padding: EdgeInsets.only(left: 8), child: Text('Aucun')),
          for (final p in paiementsSupprimes) _paiement(p as Map),
          if (deplaces.isNotEmpty) ...[
            _titre('Paiements gardés passés sur une autre fiche'),
            for (final p in deplaces) _paiement(p as Map, deplace: true),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entrees = _entrees;
    return Scaffold(
      appBar: AppBar(title: const Text('Doublons supprimés')),
      body: widget.fraisScolaires.doublonsSupprimes.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Aucun doublon supprimé pour le moment.',
                    textAlign: TextAlign.center),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Rechercher un nom ou un matricule',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _recherche = v),
                ),
                const SizedBox(height: 10),
                if (entrees.isEmpty) const Text('Aucun résultat.'),
                for (final d in entrees) _carte(d),
              ],
            ),
    );
  }
}
