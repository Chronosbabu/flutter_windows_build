import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

// Élèves sortis (abandon, renvoi…) : il reste dans la liste ; jusqu'à son
// dernier mois il compte normalement ; après, seulement les mois déjà payés ;
// plus aucun nouveau paiement.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final String tempDir =
      Directory.systemTemp.createTempSync('schollapp_sortis_test_').path;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProviderChannel, (MethodCall call) async {
    if (call.method == 'getApplicationDocumentsDirectory') return tempDir;
    return null;
  });

  late FraisScolaires fs;
  late Eleve present;
  late Eleve parti;

  Eleve nouvelEleve(String id) => Eleve(
        id: id,
        nom: 'Eleve$id',
        postNom: '',
        prenom: '',
        classe: '1ère',
        section: 'Primaire',
      );

  setUp(() async {
    fs = FraisScolaires();
    fs.config.sections = ['Primaire'];
    fs.config.feesBySection = {'Primaire': 30000};
    present = nouvelEleve('P1');
    parti = nouvelEleve('S1');
    fs.currentData.eleves.addAll([present, parti]);
    // Parti : a payé Septembre, Octobre et Décembre (d'avance), pas Novembre.
    fs.handlePayment(parti, 'Septembre', 60000); // Sept + Oct
    parti.paid['Decembre'] = 30000;
    parti.transactions.add({
      'id': 'TXD',
      'date': '2026-10-01',
      'mois': 'Decembre',
      'amount': 30000.0,
    });
    // Il fréquente jusqu'à Novembre (Novembre non payé = dette).
    await fs.marquerEleveSorti(parti,
        motif: 'Abandon', dernierMois: 'Novembre');
  });

  test('ES-1 il reste dans la liste, son argent reste dans les totaux',
      () {
    expect(fs.currentData.eleves.map((e) => e.id), contains('S1'));
    expect(fs.getYearTotalCollected(), 90000);
    expect(fs.mentionSortie(parti), 'Sorti (abandon) après Novembre');
  });

  test('ES-2 mois compté / non compté selon le départ et les paiements', () {
    expect(fs.eleveCompteDansMois(parti, 'Octobre'), isTrue);
    expect(fs.eleveCompteDansMois(parti, 'Novembre'), isTrue); // fréquenté
    expect(fs.eleveCompteDansMois(parti, 'Decembre'), isTrue); // payé
    expect(fs.eleveCompteDansMois(parti, 'Janvier'), isFalse);
    expect(fs.mentionSortiePourMois(parti, 'Decembre'),
        contains('avait déjà payé ce mois'));
  });

  test('ES-3 effectif et attendu des listes et synthèses', () {
    // Janvier : seul l'élève présent compte.
    final janv = fs.calculerSyntheseRapport(mois: ['Janvier']);
    expect(janv.total.eleves, 1);
    expect(janv.total.attendu, 30000);
    expect(fs.getStudentsByOrderStatus(mois: 'Janvier', enOrdre: false)
        .map((e) => e.id), ['P1']);
    expect(fs.getStudentsByOrderStatus(mois: 'Janvier', enOrdre: true),
        isEmpty);

    // Décembre (payé d'avance) : il compte, en ordre, ne doit rien.
    final dec = fs.calculerSyntheseRapport(mois: ['Decembre']);
    expect(dec.total.eleves, 2);
    expect(dec.total.paye, 30000);
    expect(dec.total.reste, 30000); // seulement l'élève présent
    expect(fs.getStudentsByOrderStatus(mois: 'Decembre', enOrdre: true)
        .map((e) => e.id), ['S1']);

    // Novembre (fréquenté, non payé) : sa dette reste.
    expect(fs.getStudentsByOrderStatus(mois: 'Novembre', enOrdre: false)
        .map((e) => e.id).toSet(), {'P1', 'S1'});

    // Année entière : dette = Novembre seulement.
    final annee = fs.calculerSyntheseRapport(mois: fs.months);
    expect(annee.calculsCoherents, isTrue);
    expect(fs.getStudentPending(parti), 30000);

    // Résumé de la liste d'ordre sur Janvier.
    expect(fs.resumeOrdre(mois: ['Janvier']).total.effectif, 1);
  });

  test('ES-4 aucun nouveau paiement (minerval)', () {
    final avant = fs.getYearTotalCollected();
    expect(fs.handlePayment(parti, 'Novembre', 30000), isEmpty);
    expect(fs.handlePaymentMoisDebloque(parti, 'Novembre', 30000), isEmpty);
    expect(fs.getYearTotalCollected(), avant);
  });

  test('ES-5 réintégration et JSON', () async {
    final json = parti.toJson();
    expect(json['sorti'], true);
    expect(json['sortieDernierMois'], 'Novembre');
    final copie = Eleve.fromJson(json);
    expect(copie.sorti, isTrue);
    expect(copie.sortieMotif, 'Abandon');
    // Un élève normal n'a aucun champ de sortie dans son JSON.
    expect(present.toJson().containsKey('sorti'), isFalse);

    await fs.reintegrerEleve(parti);
    expect(parti.sorti, isFalse);
    expect(fs.eleveCompteDansMois(parti, 'Janvier'), isTrue);
    expect(fs.handlePayment(parti, 'Novembre', 30000), isNotEmpty);
  });
}
