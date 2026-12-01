// ============================================================================
// BOUTON « RÉCUPÉRER » — tests de non-multiplication
// ----------------------------------------------------------------------------
// Symptômes signalés : après « Récupérer les données », des élèves en
// double, le nombre d'élèves qui augmente, l'argent qui augmente.
// Chaque test appuie plusieurs fois sur « Récupérer » (restoreFromServer)
// dans une situation différente et vérifie que les chiffres ne bougent pas.
// Faux serveur en mémoire (logique de app.py), aucune vraie donnée.
// ============================================================================
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

import 'sync_diagnostic_test.dart' as diag;

int nbEleves(FraisScolaires fs) => fs.currentData.eleves.length;

double totalAutresFrais(FraisScolaires fs) =>
    fs.getAutresFraisPaiementsForYear().fold(0.0, (s, p) => s + p.montant);

/// Appuie [n] fois sur « Récupérer » et vérifie que rien ne bouge.
Future<void> recupererPlusieursFois(diag.Appareil app, int n,
    {required int eleves, required double argent, double? autres}) async {
  for (var i = 0; i < n; i++) {
    final fs = await app.ouvrir();
    final r = await diag.recuperer(fs);
    expect(r['success'], isTrue, reason: 'récupération $i : $r');
    expect(nbEleves(fs), eleves, reason: 'élèves après récupération $i');
    expect(diag.totalArgent(fs), argent,
        reason: 'argent après récupération $i');
    expect(diag.totalPaid(fs), argent,
        reason: 'paid après récupération $i');
    if (autres != null) {
      expect(totalAutresFrais(fs), autres,
          reason: 'autres frais après récupération $i');
    }
    // Aucun élève en double (même nom complet).
    final noms = fs.currentData.eleves
        .map((e) => '${e.nom}|${e.postNom}|${e.prenom}')
        .toList();
    expect(noms.toSet().length, noms.length, reason: 'doublons : $noms');
  }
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

  Future<void> depart({int n = 4}) async {
    final fsA = await a.ouvrir();
    fsA.config.schoolName = 'Ecole Test';
    fsA.config.sections = ['Primaire'];
    fsA.config.feesBySection['Primaire'] = 10000;
    const noms = ['KABILA', 'MUKENDI', 'TSHIBANDA', 'ILUNGA', 'MBUYI', 'NGOY'];
    for (var i = 0; i < n; i++) {
      fsA.currentData.eleves.add(Eleve(
        id: fsA.generateLocalStudentId(noms[i]),
        nom: noms[i],
        postNom: 'P$i',
        prenom: 'Prenom$i',
        classe: '1ère',
        section: 'Primaire',
      ));
    }
    await fsA.saveData();
    expect((await diag.sauvegarder(fsA))['success'], isTrue);
    final fsB = await b.ouvrir();
    expect((await diag.recuperer(fsB))['success'], isTrue);
  }

  setUp(() {
    diag.serveur = diag.FauxServeur();
    a = diag.Appareil('A');
    b = diag.Appareil('B');
  });

  test('R1. rien n\'a changé : 5 récupérations de suite sur A et B',
          () async {
    await depart();
    var fsA = await a.ouvrir();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 7000);
    await diag.synchroniser(fsA);
    await recupererPlusieursFois(a, 5, eleves: 4, argent: 7000);
    await recupererPlusieursFois(b, 5, eleves: 4, argent: 7000);
  });

  test('R2. A a des élèves et paiements NON sauvegardés, B paie : '
      'récupérer 3 fois sur A', () async {
    await depart();
    var fsA = await a.ouvrir();
    fsA.currentData.eleves.add(Eleve(
        id: fsA.generateLocalStudentId('NOUVEAU'),
        nom: 'NOUVEAU', postNom: 'X', prenom: 'Y',
        classe: '1ère', section: 'Primaire'));
    await fsA.saveData();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'NOUVEAU'), 3000);
    await diag.pause();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 2000);
    var fsB = await b.ouvrir();
    await diag.pause();
    await diag.payer(fsB, diag.eleveParNom(fsB, 'MUKENDI'), 4000);
    await diag.synchroniser(fsB);
    await recupererPlusieursFois(a, 3, eleves: 5, argent: 9000);
    fsA = await a.ouvrir();
    await diag.synchroniser(fsA);
    await recupererPlusieursFois(b, 3, eleves: 5, argent: 9000);
  });

  test('R3. nom corrigé sur A (pas encore envoyé) et élève payé sur B',
          () async {
    await depart();
    var fsA = await a.ouvrir();
    diag.eleveParNom(fsA, 'TSHIBANDA').prenom = 'Prenom2 Corrige';
    await fsA.saveData();
    var fsB = await b.ouvrir();
    await diag.payer(fsB, diag.eleveParNom(fsB, 'TSHIBANDA'), 5000);
    await diag.synchroniser(fsB);
    await recupererPlusieursFois(a, 3, eleves: 4, argent: 5000);
    fsA = await a.ouvrir();
    expect(diag.eleveParNom(fsA, 'TSHIBANDA').prenom, 'Prenom2 Corrige');
  });

  test('R4. fichier d\'une ANCIENNE version (sans base de synchronisation) : '
      'nom corrigé ailleurs, élève sans paiement — pas de doublon', () async {
    await depart();
    var fsB = await b.ouvrir();
    diag.eleveParNom(fsB, 'ILUNGA').nom = 'ILUNGA-MWAMBA';
    await diag.synchroniser(fsB);
    // A : fichier d'avant l'étape 4 (pas de syncBase ni de révision).
    final f = File('${a.dossier}/school_fees_data.json');
    final m = json.decode(f.readAsStringSync()) as Map<String, dynamic>;
    m.remove('syncBase');
    m.remove('syncBaseConfig');
    m.remove('syncBaseResume');
    m.remove('serverRevision');
    f.writeAsStringSync(json.encode(m));
    await recupererPlusieursFois(a, 3, eleves: 4, argent: 0);
  });

  test('R5. montant d\'un paiement du minerval modifié sur B : repris sur A '
      'sans doublon', () async {
    await depart();
    var fsA = await a.ouvrir();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 8000);
    await diag.synchroniser(fsA);
    var fsB = await b.ouvrir();
    await diag.recuperer(fsB);
    final e = diag.eleveParNom(fsB, 'KABILA');
    await fsB.modifyTransactionAmount(
        eleve: e, transaction: e.transactions.single, newAmount: 6000);
    final rs = await diag.synchroniser(fsB);
    expect(rs['success'], isTrue, reason: '$rs');
    await recupererPlusieursFois(a, 3, eleves: 4, argent: 6000);
    fsA = await a.ouvrir();
    await diag.synchroniser(fsA);
    await recupererPlusieursFois(b, 2, eleves: 4, argent: 6000);
  });

  test('R6. paiement annulé sur B : disparaît sur A et ne revient pas',
          () async {
    await depart();
    var fsA = await a.ouvrir();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'MUKENDI'), 1000);
    await diag.pause();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 5000);
    await diag.synchroniser(fsA);
    var fsB = await b.ouvrir();
    await diag.recuperer(fsB);
    final e = diag.eleveParNom(fsB, 'MUKENDI');
    await fsB.cancelTransaction(eleve: e, transaction: e.transactions.single);
    final rs = await diag.synchroniser(fsB);
    expect(rs['success'], isTrue, reason: '$rs');
    await recupererPlusieursFois(a, 3, eleves: 4, argent: 5000);
    fsA = await a.ouvrir();
    await diag.synchroniser(fsA);
    await recupererPlusieursFois(b, 2, eleves: 4, argent: 5000);
  });

  test('R7. ANCIENS paiements autres frais (sans nom gardé) puis montant '
      'modifié sur B : repris sur A', () async {
    await depart();
    var fsA = await a.ouvrir();
    final f = AutreFrais(id: 'F1', nom: 'Tenue', montant: 12000);
    fsA.autresFrais.add(f);
    final p = await fsA.payAutreFrais(
        frais: f, eleve: diag.eleveParNom(fsA, 'KABILA'), montantSaisi: 5000);
    // Comme un paiement enregistré par l'ancienne version (sans nom).
    p.eleveNom = '';
    p.eleveClasse = '';
    p.eleveSection = '';
    await fsA.saveData();
    await diag.synchroniser(fsA);
    var fsB = await b.ouvrir();
    await diag.recuperer(fsB);
    final pb = fsB.getAutresFraisPaiementsForYear().single;
    await fsB.modifierMontantPaiementAutreFrais(
        paiement: pb, eleve: diag.eleveParNom(fsB, 'KABILA'), newMontant: 3000);
    await diag.synchroniser(fsB);
    await recupererPlusieursFois(a, 3, eleves: 4, argent: 0, autres: 3000);
  });

  test('R8. paiement « sans élève » rattaché sur B : repris sur A',
          () async {
    await depart();
    var fsA = await a.ouvrir();
    final f = AutreFrais(id: 'F1', nom: 'Tenue', montant: 12000);
    fsA.autresFrais.add(f);
    final p = await fsA.payAutreFrais(
        frais: f, eleve: diag.eleveParNom(fsA, 'KABILA'), montantSaisi: 5000);
    p.eleveId = 'ID_DISPARU';
    await fsA.saveData();
    await diag.synchroniser(fsA);
    var fsB = await b.ouvrir();
    await diag.recuperer(fsB);
    final orphelin = fsB.paiementsAutresFraisSansEleve().single;
    await fsB.rattacherPaiementAutreFrais(
        paiement: orphelin, eleve: diag.eleveParNom(fsB, 'MUKENDI'));
    await diag.synchroniser(fsB);
    await recupererPlusieursFois(a, 2, eleves: 4, argent: 0, autres: 5000);
    fsA = await a.ouvrir();
    expect(fsA.paiementsAutresFraisSansEleve(), isEmpty);
    expect(fsA.getAutresFraisPaiementsForYear().single.eleveId,
        diag.eleveParNom(fsA, 'MUKENDI').id);
  });

  test('R9. élève archivé sur A pendant que B le paie : récupérer 3 fois',
          () async {
    await depart();
    var fsA = await a.ouvrir();
    await fsA.archiverEtSupprimerEleve(diag.eleveParNom(fsA, 'ILUNGA'));
    var fsB = await b.ouvrir();
    await diag.payer(fsB, diag.eleveParNom(fsB, 'ILUNGA'), 2000);
    await diag.synchroniser(fsB);
    for (var i = 0; i < 3; i++) {
      fsA = await a.ouvrir();
      await diag.recuperer(fsA);
      expect(nbEleves(fsA), 3);
      expect(fsA.elevesSupprimesData.eleves
          .where((e) => e.nom == 'ILUNGA').length, 1);
    }
  });

  test('R10. fichier local abîmé : reprise sur la copie de sécurité puis '
      'récupération — rien en double', () async {
    await depart();
    var fsA = await a.ouvrir();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 4000);
    await diag.synchroniser(fsA);
    await diag.recuperer(await a.ouvrir()); // crée une copie de sécurité
    fsA = await a.ouvrir();
    await diag.pause();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'MUKENDI'), 3000);
    await diag.synchroniser(fsA);
    File('${a.dossier}/school_fees_data.json').writeAsStringSync('{abîmé');
    await recupererPlusieursFois(a, 3, eleves: 4, argent: 7000);
  });

  test('R11. dépenses et entrées : récupérer plusieurs fois ne les double '
      'pas', () async {
    await depart();
    var fsA = await a.ouvrir();
    fsA.config.administrations = [
      Administration(nom: 'Activités', pourcentage: 100)
    ];
    await fsA.saveData();
    await diag.payer(fsA, diag.eleveParNom(fsA, 'KABILA'), 10000);
    await fsA.addDepense(
        motif: 'Craie', montant: 1500, portee: kDepenseGlobale,
        sections: const [], rubrique: 'Activités');
    await diag.synchroniser(fsA);
    for (final app in [a, b, a, b]) {
      final fs = await app.ouvrir();
      await diag.recuperer(fs);
      expect(fs.getDepensesForYear().length, 1);
      expect(fs.getDepensesForYear().single.montant, 1500);
    }
  });

  test('R12. type d\'autre frais supprimé : l\'argent déjà payé reste '
      '(comme le promet le message de confirmation)', () async {
    await depart();
    var fsA = await a.ouvrir();
    final f = AutreFrais(id: 'F1', nom: 'Tenue', montant: 12000);
    fsA.autresFrais.add(f);
    await fsA.payAutreFrais(
        frais: f, eleve: diag.eleveParNom(fsA, 'KABILA'), montantSaisi: 5000);
    await diag.synchroniser(fsA);
    var fsB = await b.ouvrir();
    await diag.recuperer(fsB);
    await fsB.deleteAutreFrais('F1');
    final rs = await diag.synchroniser(fsB);
    expect(rs['success'], isTrue, reason: '$rs');
    expect(totalAutresFrais(fsB), 5000);
    for (final app in [a, b, a]) {
      final fs = await app.ouvrir();
      await diag.synchroniser(fs);
      expect(totalAutresFrais(fs), 5000);
      expect(fs.autresFrais.where((x) => x.id == 'F1'), isEmpty);
    }
  });
}
