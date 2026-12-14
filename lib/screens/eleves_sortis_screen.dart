import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import '../frais_scolaires.dart';
import '../models.dart';

// ============================================================================
// ⚡ ÉLÈVES SORTIS (abandon, renvoi, déménagement…)
// ----------------------------------------------------------------------------
// • « Marquer comme sorti » : motif + dernier mois fréquenté + remarque.
// • « Réintégrer » : l'élève redevient un élève normal.
// • Écran « Élèves sortis » : la liste, ce que chacun avait payé, ce qu'il
//   devait encore pour les mois fréquentés, et le bouton Réintégrer.
// Les règles de calcul sont dans frais_scolaires.dart (moisApresSortie…).
// ============================================================================

const List<String> motifsSortie = [
  'Abandon',
  'Renvoi',
  'Déménagement / changement d\'école',
  'Autre',
];

String _fc(double v) => '${formatMontant(v)} FC';

/// Mot de passe administrateur (s'il est défini). Vrai si on peut continuer.
Future<bool> _verifierMotDePasse(BuildContext context) async {
  final appState = Provider.of<AppState>(context, listen: false);
  final String? attendu = appState.backupPassword;
  if (attendu == null || attendu.isEmpty) return true;
  final ctrl = TextEditingController();
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Vérification Administrateur'),
      content: TextField(
        controller: ctrl,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Mot de passe'),
        onSubmitted: (_) =>
            Navigator.pop(ctx, ctrl.text.trim() == attendu),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler')),
        ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim() == attendu),
            child: const Text('Confirmer')),
      ],
    ),
  );
  if (ok == false && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mot de passe incorrect.')));
  }
  return ok == true;
}

/// Mois payés (même en partie) APRÈS le mois choisi comme dernier mois.
List<String> _moisPayesApres(FraisScolaires fs, Eleve e, String dernier) {
  final int i = fs.months.indexOf(dernier);
  return [
    for (int k = i + 1; k < fs.months.length; k++)
      if ((e.paid[fs.months[k]] ?? 0) > 0) fs.months[k],
  ];
}

/// Fenêtre « Marquer comme sorti ». Retourne vrai si l'élève a été marqué.
Future<bool> demanderSortieEleve(
    BuildContext context, FraisScolaires fs, Eleve e) async {
  if (!await _verifierMotDePasse(context)) return false;
  if (!context.mounted) return false;

  String motif = motifsSortie.first;
  String dernier = fs.currentSchoolMonthName ?? fs.months.last;
  final remarqueCtrl = TextEditingController();

  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) {
        final apres = _moisPayesApres(fs, e, dernier);
        final double payeApres =
            apres.fold(0.0, (s, m) => s + (e.paid[m] ?? 0));
        return AlertDialog(
          title: Text('Marquer comme sorti : ${e.nom} ${e.postNom} '
              '${e.prenom}'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: motif,
                    decoration: const InputDecoration(labelText: 'Motif'),
                    items: [
                      for (final m in motifsSortie)
                        DropdownMenuItem(value: m, child: Text(m)),
                    ],
                    onChanged: (v) => setD(() => motif = v ?? motif),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: dernier,
                    decoration: const InputDecoration(
                        labelText: 'Dernier mois fréquenté'),
                    items: [
                      for (final m in fs.months)
                        DropdownMenuItem(value: m, child: Text(m)),
                    ],
                    onChanged: (v) => setD(() => dernier = v ?? dernier),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: remarqueCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Remarque (facultatif)'),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    "• Il reste dans la liste de sa classe avec la mention "
                    "« Sorti ».\n"
                    "• Jusqu'à $dernier : compté normalement (ce qu'il doit "
                    "encore pour ces mois reste dû).\n"
                    "• Après $dernier : compté seulement pour les mois qu'il "
                    "avait déjà payés (l'argent reste dans les rapports, avec "
                    "la mention « Sorti »). Les autres mois, il ne compte "
                    "plus dans l'effectif.\n"
                    "• Plus aucun paiement ne pourra être enregistré pour "
                    "lui. Bouton « Réintégrer » s'il revient.",
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  if (apres.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(8),
                      color: Colors.orange.shade50,
                      child: Text(
                        "Il avait déjà payé d'avance après $dernier : "
                        "${apres.join(', ')} (${_fc(payeApres)}). Cet argent "
                        "reste à l'école et compté dans les rapports.",
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annuler')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.brown,
                  foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Marquer comme sorti'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true) return false;
  await fs.marquerEleveSorti(e,
      motif: motif, dernierMois: dernier, remarque: remarqueCtrl.text);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${e.nom} ${e.prenom} : ${fs.mentionSortie(e)}. '
          'Pensez à sauvegarder sur le serveur.'),
    ));
  }
  return true;
}

/// Fenêtre « Réintégrer ». Retourne vrai si l'élève a été réintégré.
Future<bool> demanderReintegration(
    BuildContext context, FraisScolaires fs, Eleve e) async {
  if (!await _verifierMotDePasse(context)) return false;
  if (!context.mounted) return false;
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Réintégrer ${e.nom} ${e.postNom} ${e.prenom} ?'),
      content: const Text(
          "Il redevient un élève normal : compté dans l'effectif et le "
          "montant attendu de tous les mois, et on peut de nouveau "
          "enregistrer ses paiements."),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler')),
        ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Réintégrer')),
      ],
    ),
  );
  if (ok != true) return false;
  await fs.reintegrerEleve(e);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${e.nom} ${e.prenom} a été réintégré(e). '
          'Pensez à sauvegarder sur le serveur.'),
    ));
  }
  return true;
}

/// Écran « Élèves sortis ».
class ElevesSortisScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const ElevesSortisScreen({super.key, required this.fraisScolaires});

  @override
  State<ElevesSortisScreen> createState() => _ElevesSortisScreenState();
}

class _ElevesSortisScreenState extends State<ElevesSortisScreen> {
  FraisScolaires get fs => widget.fraisScolaires;

  /// Ce qu'il doit encore pour les mois fréquentés (jusqu'à son départ).
  double _resteDu(Eleve e) {
    double r = 0;
    for (final m in fs.months) {
      if (fs.moisApresSortie(e, m)) continue;
      final d = fs.getRequiredForMonthForEleve(e, m) - (e.paid[m] ?? 0);
      if (d > 0) r += d;
    }
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final eleves = fs.elevesSortis
      ..sort((a, b) {
        final c = a.classe.compareTo(b.classe);
        return c != 0 ? c : a.nom.compareTo(b.nom);
      });
    final double totalPaye =
        eleves.fold(0.0, (s, e) => s + fs.getStudentTotalPaid(e));
    final double totalDu = eleves.fold(0.0, (s, e) => s + _resteDu(e));

    return Scaffold(
      appBar: AppBar(title: const Text('Élèves sortis')),
      body: eleves.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  "Aucun élève sorti.\n\nPour marquer un élève (abandon, "
                  "renvoi…), ouvrez sa fiche dans « Liste des élèves » puis "
                  "« Marquer comme sorti ».",
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.brown.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${eleves.length} élève(s) sorti(s) cette année\n'
                    'Payé avant le départ : ${_fc(totalPaye)} '
                    '(compté dans la caisse et les rapports)\n'
                    'Reste dû pour les mois fréquentés : ${_fc(totalDu)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: eleves.length,
                    itemBuilder: (ctx, i) {
                      final e = eleves[i];
                      final du = _resteDu(e);
                      return Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 5),
                        child: ListTile(
                          leading: const Icon(Icons.logout,
                              color: Colors.brown),
                          title: Text('${e.nom} ${e.postNom} ${e.prenom}'),
                          subtitle: Text(
                            '${e.section} - ${e.classe}  |  ID : ${e.id}\n'
                            '${fs.mentionSortie(e)}'
                            '${e.sortieDate.isNotEmpty ? ' (noté le ${e.sortieDate})' : ''}\n'
                            'Payé : ${_fc(fs.getStudentTotalPaid(e))}'
                            '${du > 0 ? '  |  Doit encore : ${_fc(du)}' : ''}'
                            '${e.sortieRemarque.isNotEmpty ? '\nRemarque : ${e.sortieRemarque}' : ''}',
                          ),
                          isThreeLine: true,
                          trailing: TextButton.icon(
                            icon: const Icon(Icons.undo),
                            label: const Text('Réintégrer'),
                            onPressed: () async {
                              if (await demanderReintegration(
                                  context, fs, e)) {
                                if (mounted) setState(() {});
                              }
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
