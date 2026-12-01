// ============================================================================
// DÉCONNEXION FORCÉE (promoteur / connexion refusée) puis RECONNEXION
// ----------------------------------------------------------------------------
// Depuis l'authentification par téléphone, un ordinateur peut être
// déconnecté SANS passer par Paramètres › Déconnexion : main.dart appelle
// seulement appState.logout(), le fichier local reste. À la reconnexion,
// RecoveryScreen._restoreAllData fait : loadData() puis
// mergeRestoredData(données du serveur) puis saveData().
// Ces tests reproduisent exactement ce chemin (faux serveur en mémoire,
// aucune vraie donnée).
// ============================================================================
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

import 'sync_diagnostic_test.dart' as diag;

/// Exactement ce que fait RecoveryScreen._restoreAllData.
Future<FraisScolaires> reconnexionEcran(
    diag.Appareil app, String code, String mdp) async {
  diag.dossierCourant = app.dossier;
  final r = await diag.avecServeur(() => http.get(
    Uri.parse('https://jsinf.onrender.com/restore?school_code=$code'),
    headers: {'X-Backup-Password': mdp},
  ));
  expect(r.statusCode, 200, reason: r.body);
  final data = json.decode(r.body) as Map<String, dynamic>;
  final fs = FraisScolaires();
  fs.schoolCode = code;
  await fs.loadData();
  await fs.mettreDeCoteDonneesAutreEcole(code);
  fs.schoolCode = code;
  await fs.mergeRestoredData(data);
  await fs.saveData();
  return fs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canal, (MethodCall call) async {
    return diag.dossierCourant;
  });

  late diag.Appareil a;
  late diag.Appareil b;

  Future<void> creerEcole(diag.Appareil app, String code, List<String> noms,
      {String mdp = diag.kMdp}) async {
    final fs = await app.ouvrir();
    fs.config.schoolName = 'Ecole $code';
    fs.config.sections = ['Primaire'];
    fs.config.feesBySection['Primaire'] = 10000;
    for (var i = 0; i < noms.length; i++) {
      fs.currentData.eleves.add(Eleve(
        id: fs.generateLocalStudentId(noms[i]),
        nom: noms[i],
        postNom: 'P$i',
        prenom: 'Prenom$i',
        classe: '1ère',
        section: 'Primaire',
      ));
    }
    await fs.saveData();
    final r = await diag.avecServeur(() => fs.backupToServer(code, mdp));
    expect(r['success'], isTrue, reason: '$r');
  }

  setUp(() {
    diag.serveur = diag.FauxServeur();
    a = diag.Appareil('A');
    b = diag.Appareil('B');
  });

  test('F1. même école : A déconnecté de force avec des paiements non '
      'sauvegardés, B paie entre-temps, A se reconnecte : rien de perdu, '
      'rien de doublé', () async {
    await creerEcole(a, diag.kCode, ['KABILA', 'MUKENDI', 'TSHIBANDA']);
    var fsB = await reconnexionEcran(b, diag.kCode, diag.kMdp);
    expect(fsB.currentData.eleves.length, 3);

    // A paie sans sauvegarder, puis est déconnecté (fichier local gardé).
    var fsA = await a.ouvrir();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 6000);
    // B paie et synchronise.
    fsB = await b.ouvrir();
    await diag.pause();
    await diag.payer(fsB, diag.eleveParNom(fsB, 'MUKENDI'), 4000);
    expect((await diag.synchroniser(fsB))['success'], isTrue);

    // Reconnexion de A par l'écran de connexion, deux fois de suite.
    for (var i = 0; i < 2; i++) {
      fsA = await reconnexionEcran(a, diag.kCode, diag.kMdp);
      expect(fsA.currentData.eleves.length, 3);
      expect(diag.totalArgent(fsA), 10000);
      expect(diag.totalPaid(fsA), 10000);
    }
    // Puis synchronisation normale des deux côtés.
    fsA = await a.ouvrir();
    expect((await diag.synchroniser(fsA))['success'], isTrue);
    fsB = await b.ouvrir();
    expect((await diag.synchroniser(fsB))['success'], isTrue);
    for (final fs in [fsA, fsB]) {
      expect(fs.currentData.eleves.length, 3);
      expect(diag.totalArgent(fs), 10000);
    }
  });

  test('F2. AUTRE école sur le même ordinateur après une déconnexion '
      'forcée : les élèves de la 1re école ne doivent pas y entrer',
          () async {
    await creerEcole(a, diag.kCode, ['KABILA', 'MUKENDI']);
    var fsA = await a.ouvrir();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 5000);

    // Une deuxième école existe sur le serveur (créée ailleurs, par B).
    await creerEcole(b, 'AUTREECOLE', ['NGOY', 'MBUYI', 'ILUNGA']);

    // A est déconnecté de force puis on s'y connecte avec l'autre école.
    final fsA2 = await reconnexionEcran(a, 'AUTREECOLE', diag.kMdp);
    final noms = fsA2.currentData.eleves.map((e) => e.nom).toSet();
    expect(noms, {'NGOY', 'MBUYI', 'ILUNGA'},
        reason: 'élèves trouvés : $noms');
    expect(diag.totalArgent(fsA2), 0);

    // Les données de la 1re école ne sont pas perdues : copie à part.
    final copies = Directory(a.dossier)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.contains('autre_ecole_${diag.kCode}'))
        .toList();
    expect(copies.length, 1);
    expect(copies.first.readAsStringSync(), contains('KABILA'));

    // La sauvegarde suivante n'envoie pas les élèves de la 1re école.
    final r = await diag.avecServeur(
            () => fsA2.backupToServer('AUTREECOLE', diag.kMdp));
    expect(r['success'], isTrue, reason: '$r');
    final fsVerif = await reconnexionEcran(b, 'AUTREECOLE', diag.kMdp);
    expect(fsVerif.currentData.eleves.map((e) => e.nom).toSet(),
        {'NGOY', 'MBUYI', 'ILUNGA'});
  });

  test('F3. activation d\'une NOUVELLE école après une déconnexion forcée '
      '(écran d\'accueil) : l\'ordinateur repart vide', () async {
    await creerEcole(a, diag.kCode, ['KABILA', 'MUKENDI']);
    // Écran d'accueil : chargement du fichier local, code de la session =
    // nouvelle école.
    diag.dossierCourant = a.dossier;
    final fs = FraisScolaires();
    await fs.loadData();
    expect(fs.currentData.eleves.length, 2);
    final copie = await fs.mettreDeCoteDonneesAutreEcole('NOUVELLE');
    expect(copie, isNotNull);
    expect(fs.currentData.eleves, isEmpty);
    expect(fs.schoolCode, 'NOUVELLE');
    // Relecture : toujours vide.
    final fs2 = await a.ouvrir();
    expect(fs2.currentData.eleves, isEmpty);
  });

  test('F4. même école (code en minuscules) : rien n\'est mis de côté',
          () async {
    await creerEcole(a, diag.kCode, ['KABILA']);
    final fs = await a.ouvrir();
    final copie =
    await fs.mettreDeCoteDonneesAutreEcole(diag.kCode.toLowerCase());
    expect(copie, isNull);
    expect(fs.currentData.eleves.length, 1);
  });
}
