// ============================================================================
// « Récupérer une copie de sécurité » — déconnexion sans sauvegarde
// ----------------------------------------------------------------------------
// Une école travaille (élève + paiement non envoyés au serveur), se
// déconnecte SANS sauvegarder, se reconnecte, fait beaucoup de sauvegardes,
// puis récupère la copie « avant déconnexion » : tout son travail revient,
// sans doublon, et part au serveur à la synchronisation suivante.
// Faux serveur en mémoire, aucune vraie donnée.
// ============================================================================
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

import 'sync_diagnostic_test.dart' as diag;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canal, (MethodCall call) async {
    return diag.dossierCourant;
  });

  setUp(() => diag.serveur = diag.FauxServeur());

  test('CS1. travail non sauvegardé récupéré après déconnexion', () async {
    final a = diag.Appareil('A');
    var fs = await a.ouvrir();
    fs.config.schoolName = 'Ecole Test';
    fs.config.sections = ['Primaire'];
    fs.config.feesBySection['Primaire'] = 10000;
    for (final n in ['KABILA', 'MUKENDI', 'TSHIBANDA']) {
      fs.currentData.eleves.add(Eleve(
          id: fs.generateLocalStudentId(n),
          nom: n, postNom: 'P', prenom: 'Q',
          classe: '1ère', section: 'Primaire'));
    }
    await fs.saveData();
    expect((await diag.sauvegarder(fs))['success'], isTrue);

    // Travail du jour, jamais envoyé au serveur.
    fs.currentData.eleves.add(Eleve(
        id: fs.generateLocalStudentId('NOUVEAU'),
        nom: 'NOUVEAU', postNom: 'X', prenom: 'Y',
        classe: '1ère', section: 'Primaire'));
    await fs.saveData();
    await diag.payer(fs, diag.eleveParNom(fs, 'NOUVEAU'), 3000);
    await diag.pause();
    await diag.payer(fs, diag.eleveParNom(fs, 'KABILA'), 2000);

    // Déconnexion SANS sauvegarde.
    await fs.clearLocalData();

    // Reconnexion : l'ordinateur reprend le serveur (3 élèves, 0 FC).
    fs = await a.ouvrir();
    expect((await diag.recuperer(fs))['success'], isTrue);
    expect(fs.currentData.eleves.length, 3);
    expect(diag.totalArgent(fs), 0);

    // Beaucoup de sauvegardes : la copie « avant déconnexion » doit rester.
    for (var i = 0; i < 35; i++) {
      expect((await diag.synchroniser(fs))['success'], isTrue);
    }

    final copies = await fs.listerCopiesSecurite();
    final deco =
    copies.where((c) => c['raison'] == 'avant_deconnexion').toList();
    expect(deco, hasLength(1), reason: 'copie avant déconnexion gardée');
    expect((deco.first['resume'] as Map)['eleves'], 4);
    expect((deco.first['resume'] as Map)['transactions'], 2);
    expect(copies.where((c) => c['raison'] != 'avant_deconnexion').length,
        lessThanOrEqualTo(30));

    // Récupération de la copie.
    final r = await fs.recupererCopieSecurite(deco.first['chemin'] as String);
    expect(r['success'], isTrue, reason: '$r');
    expect(fs.currentData.eleves.length, 4);
    expect(diag.totalArgent(fs), 5000);

    // Récupérer une 2e fois ne crée pas de doublon.
    final r2 = await fs.recupererCopieSecurite(deco.first['chemin'] as String);
    expect(r2['success'], isTrue);
    expect(fs.currentData.eleves.length, 4);
    expect(diag.totalArgent(fs), 5000);

    // La copie choisie existe toujours (jamais supprimée).
    final apres = await fs.listerCopiesSecurite();
    expect(apres.any((c) => c['chemin'] == deco.first['chemin']), isTrue);

    // Synchroniser : un autre ordinateur reçoit tout.
    expect((await diag.synchroniser(fs))['success'], isTrue);
    final b = diag.Appareil('B');
    final fsB = await b.ouvrir();
    expect((await diag.recuperer(fsB))['success'], isTrue);
    expect(fsB.currentData.eleves.length, 4);
    expect(diag.totalArgent(fsB), 5000);
  });
}
