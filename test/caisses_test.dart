import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

// ============================================================================
// Caisses séparées (frais principaux / autres frais / argent retenu) et
// montants de rapport des autres frais.
// ============================================================================
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final String tempDir =
      Directory.systemTemp.createTempSync('schollapp_caisses_test_').path;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProviderChannel, (MethodCall call) async {
    if (call.method == 'getApplicationDocumentsDirectory') return tempDir;
    return null;
  });

  late FraisScolaires fs;
  late String annee;
  late int debut;

  Eleve eleve(String id, String section, String classe) => Eleve(
        id: id,
        nom: 'Nom$id',
        postNom: '',
        prenom: '',
        classe: classe,
        section: section,
      );

  void remettreRapportAZero() {
    rapportPersonnalise.actif = false;
    rapportPersonnalise.parSection = {};
    rapportPersonnalise.parClasse = {};
    rapportPersonnalise.autresActif = false;
    rapportPersonnalise.parAutreFrais = {};
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    remettreRapportAZero();
    fs = FraisScolaires();
    fs.config.sections = ['Primaire', 'Secondaire'];
    fs.config.feesBySection = {'Primaire': 65000, 'Secondaire': 80000};
    fs.config.administrations = [
      Administration(nom: 'Fonctionnement', pourcentage: 60),
      Administration(nom: 'Construction', pourcentage: 40),
    ];
    annee = fs.currentYear;
    debut = int.parse(annee.split('-').first);
  });

  tearDown(remettreRapportAZero);

  test('CA-1 anciennes données : sans « caisse » = caisse principale, JSON '
      'inchangé', () {
    final d = Depense.fromJson({
      'id': 'D1',
      'motif': 'Craies',
      'montant': 1000,
      'date': DateTime(debut, 10, 1).toIso8601String(),
    });
    expect(d.caisse, kCaissePrincipale);
    expect(d.toJson().containsKey('caisse'), isFalse);
    final e = Entree.fromJson({
      'id': 'E1',
      'montant': 500,
      'type': kEntreeDon,
      'justification': 'x',
      'date': DateTime(debut, 10, 1).toIso8601String(),
    });
    expect(e.caisse, kCaissePrincipale);
    expect(e.toJson().containsKey('caisse'), isFalse);

    final d2 = Depense.fromJson({...d.toJson(), 'caisse': kCaisseRetenue});
    expect(d2.caisse, kCaisseRetenue);
    expect(Depense.fromJson(d2.toJson()).caisse, kCaisseRetenue);
    expect(Depense.fromJson({...d.toJson(), 'caisse': 'inconnue'}).caisse,
        kCaissePrincipale);
  });

  test('CA-2 les fonctions d\'origine ne voient que la caisse principale',
      () async {
    fs.depensesByYear[annee] = [
      Depense(
          id: 'P1',
          motif: 'Craies',
          montant: 10000,
          date: DateTime(debut, 10, 2),
          rubrique: 'Fonctionnement'),
      Depense(
          id: 'A1',
          motif: 'Imprimés État',
          montant: 3000,
          date: DateTime(debut, 10, 2),
          rubrique: 'Autre',
          caisse: kCaisseAutresFrais),
      Depense(
          id: 'R1',
          motif: 'Secret',
          montant: 2000,
          date: DateTime(debut, 10, 2),
          rubrique: 'Autre',
          caisse: kCaisseRetenue),
    ];
    expect(fs.getTotalDepenses(), 10000);
    expect(fs.getDepensesForYear().map((d) => d.id), ['P1']);
    expect(fs.getTotalDepensesCaisse(kCaisseAutresFrais), 3000);
    expect(fs.getTotalDepensesCaisse(kCaisseRetenue), 2000);
    expect(fs.computeDepensesStats('year').totalDepenses, 10000);
    expect(fs.depensesStatsPourMois('Octobre').totalDepenses, 10000);
    expect(fs.getTotalDepensesParPortee(kDepenseGlobale), 10000);

    // « Tout effacer » d'une caisse ne touche pas les autres.
    await fs.clearDepensesCaisse(kCaisseAutresFrais);
    expect(fs.getTotalDepensesCaisse(kCaisseAutresFrais), 0);
    expect(fs.getTotalDepenses(), 10000);
    expect(fs.getTotalDepensesCaisse(kCaisseRetenue), 2000);
    expect(fs.getDepensesSupprimees().length, 0);
    expect(fs.getDepensesSupprimees(caisse: kCaisseAutresFrais).length, 1);
    await fs.clearDepensesForYear();
    expect(fs.getTotalDepenses(), 0);
    expect(fs.getTotalDepensesCaisse(kCaisseRetenue), 2000);
  });

  test('CA-3 caisse Autres frais : administrations du Frais de l\'État, '
      'autres types, soldes', () async {
    final e1 = eleve('E1', 'Primaire', '1ère');
    final e2 = eleve('E2', 'Secondaire', '1ère');
    fs.currentData.eleves.addAll([e1, e2]);
    final etat = AutreFrais(id: 'F1', nom: "Frais de l'État", montant: 30000);
    final aide = AutreFrais(id: 'F2', nom: "Frais d'aide", montant: 5000);
    fs.autresFrais.addAll([etat, aide]);
    fs.autresFraisAdministrations = [
      AutreFraisAdministration(id: 'A', nom: 'Inspection', pourcentage: 70),
      AutreFraisAdministration(id: 'B', nom: 'Division', pourcentage: 30),
    ];
    await fs.payAutreFrais(frais: etat, eleve: e1, montantSaisi: 30000);
    await fs.payAutreFrais(frais: etat, eleve: e2, montantSaisi: 30000);
    await fs.payAutreFrais(frais: aide, eleve: e1, montantSaisi: 5000);

    expect(fs.totalCollecteCaisse(kCaisseAutresFrais), 65000);
    final noms =
        fs.getRubriquesDisponiblesCaisse(kCaisseAutresFrais).toList();
    expect(noms, ['Inspection', 'Division', "Frais d'aide", 'Autre']);

    final stats = fs.computeDepensesStatsCaisse(kCaisseAutresFrais, 'year');
    expect(stats.totalCollecte, 65000);
    expect(stats.rubriqueParNom('Inspection')!.collecte, closeTo(42000, .01));
    expect(stats.rubriqueParNom('Division')!.collecte, closeTo(18000, .01));
    expect(stats.rubriqueParNom("Frais d'aide")!.collecte, 5000);

    await fs.addDepense(
        motif: 'Transport inspection',
        montant: 12000,
        rubrique: 'Inspection',
        caisse: kCaisseAutresFrais);
    expect(
        fs.getSoldeDisponibleRubrique(
            rubrique: 'Inspection',
            portee: kDepenseGlobale,
            caisse: kCaisseAutresFrais),
        closeTo(30000, .01));
    // Section Primaire seulement : 70 % de 30 000.
    expect(
        fs.getSoldeDisponibleRubrique(
            rubrique: 'Inspection',
            portee: kDepenseIndependante,
            sections: ['Primaire'],
            caisse: kCaisseAutresFrais),
        closeTo(21000, .01));
    // La caisse principale n'est pas touchée.
    expect(fs.getTotalDepenses(), 0);

    final apres = fs.computeDepensesStatsCaisse(kCaisseAutresFrais, 'year');
    expect(apres.totalDepenses, 12000);
    expect(apres.reste, closeTo(53000, .01));

    // Entrée dans la caisse Autres frais.
    final err = await fs.addEntree(
        montant: 1000,
        type: kEntreeDon,
        justification: 'Don',
        rubrique: "Frais d'aide",
        caisse: kCaisseAutresFrais);
    expect(err, isNull);
    expect(fs.getTotalEntrees(), 0);
    expect(fs.getTotalEntreesCaisse(kCaisseAutresFrais), 1000);
    expect(
        fs.getSoldeDisponibleRubrique(
            rubrique: "Frais d'aide",
            portee: kDepenseGlobale,
            caisse: kCaisseAutresFrais),
        6000);
  });

  test('CA-4 argent retenu du minerval : séparé de la caisse principale',
      () {
    final e1 = eleve('E1', 'Primaire', '1ère');
    e1.paid['Septembre'] = 65000;
    e1.paid['Octobre'] = 32500;
    e1.transactions.addAll([
      {'mois': 'Septembre', 'amount': 65000, 'date': '$debut-09-10'},
      {'mois': 'Octobre', 'amount': 20000, 'date': '$debut-10-05'},
      {'mois': 'Octobre', 'amount': 12500, 'date': '$debut-10-20'},
    ]);
    fs.currentData.eleves.add(e1);

    // Fonction inactive : rien n'est retenu, caisse principale = réel.
    expect(fs.totalCollecteCaisse(kCaissePrincipale), 97500);
    expect(fs.totalCollecteCaisse(kCaisseRetenue), 0);

    rapportPersonnalise.actif = true;
    rapportPersonnalise.parSection = {'Primaire': 60000};
    // 65 000 -> 60 000 ; 32 500 -> 30 000 : retenu 5 000 + 2 500.
    expect(fs.totalCollecteCaisse(kCaissePrincipale), closeTo(90000, .01));
    expect(fs.totalCollecteCaisse(kCaisseRetenue), closeTo(7500, .01));
    expect(fs.differenceAccumuleeRapport().total, closeTo(7500, .01));

    // Les deux versements d'octobre se partagent les 2 500 retenus.
    final oct = fs
        .mouvementsCaisse(kCaisseRetenue)
        .where((m) => m.moisScolaire == 'Octobre')
        .toList();
    expect(oct.length, 2);
    expect(oct.fold(0.0, (s, m) => s + m.montant), closeTo(2500, .01));
    expect(oct.first.date, DateTime(debut, 10, 5));

    final stats = fs.computeDepensesStatsCaisse(kCaisseRetenue, 'month',
        mois: 'Octobre');
    expect(stats.totalCollecte, closeTo(2500, .01));
    expect(fs.getRubriquesDisponiblesCaisse(kCaisseRetenue),
        ['Minerval — argent retenu', 'Autre']);

    // Répartition principale : montants du rapport (90 000).
    final stPrinc = fs.computeDepensesStatsCaisse(kCaissePrincipale, 'year');
    expect(stPrinc.totalCollecte, closeTo(90000, .01));
    expect(stPrinc.rubriqueParNom('Fonctionnement')!.collecte,
        closeTo(54000, .01));
    expect(
        fs.getSoldeDisponibleRubrique(
            rubrique: 'Fonctionnement', portee: kDepenseGlobale),
        closeTo(54000, .01));
    expect(fs.getRepartitionForOptionPeriod('Primaire', 'year').total,
        closeTo(90000, .01));
    expect(fs.getMonthlyEvolution()[1], closeTo(30000, .01));

    final resume = fs.resumeArgentRetenu();
    expect(resume.length, 1);
    expect(resume.first.retenu, closeTo(7500, .01));
  });

  test('CA-5 montants de rapport des autres frais (partiel et tranches)',
      () async {
    final e1 = eleve('E1', 'Primaire', '1ère');
    final e2 = eleve('E2', 'Secondaire', '2ème');
    fs.currentData.eleves.addAll([e1, e2]);
    final etat = AutreFrais(
      id: 'F1',
      nom: "Frais de l'État",
      montant: 30000,
      montantsParSection: {'Secondaire': 40000},
    );
    fs.autresFrais.add(etat);
    final p1 = await fs.payAutreFrais(frais: etat, eleve: e1, montantSaisi: 15000);
    final p2 = await fs.payAutreFrais(frais: etat, eleve: e2, montantSaisi: 40000);

    // Inactif : montant réel.
    expect(fs.versMontantRapportAutreFrais(p1, e1), 15000);

    rapportPersonnalise.autresActif = true;
    rapportPersonnalise.parAutreFrais = {
      fs.normaliserNomFrais(etat.nom): MontantsRapportAutreFrais(
        tout: 20000,
        parSection: {'Secondaire': 32000},
      ),
    };
    // 15 000 payés sur 30 000 dus, rapport 20 000 -> 10 000.
    expect(fs.versMontantRapportAutreFrais(p1, e1), closeTo(10000, .01));
    // Secondaire : 40 000 -> 32 000 (la section prime sur « toute l'école »).
    expect(fs.versMontantRapportAutreFrais(p2, e2), closeTo(32000, .01));
    expect(fs.montantDuRapportAutreFrais(etat, e1), 20000);

    // Caisse Autres frais = montants du rapport ; retenu = la différence.
    expect(fs.totalCollecteCaisse(kCaisseAutresFrais), closeTo(42000, .01));
    expect(fs.totalCollecteCaisse(kCaisseRetenue), closeTo(13000, .01));
    expect(fs.getRubriquesDisponiblesCaisse(kCaisseRetenue),
        ["Frais de l'État — argent retenu", 'Autre']);

    // Un montant du rapport supérieur au montant dû n'a aucun effet.
    rapportPersonnalise.parAutreFrais = {
      fs.normaliserNomFrais(etat.nom): MontantsRapportAutreFrais(tout: 35000),
    };
    expect(fs.versMontantRapportAutreFrais(p1, e1), 15000);
    expect(fs.versMontantRapportAutreFrais(p2, e2), closeTo(35000, .01));

    expect(fs.plageMontantsReelsAutreFrais(fs.normaliserNomFrais(etat.nom)),
        [30000, 40000]);
    expect(
        fs.plageMontantsReelsAutreFrais(fs.normaliserNomFrais(etat.nom),
            section: 'Secondaire'),
        [40000, 40000]);
  });

  test('CA-6 la caisse Argent retenu reste hors du journal visible et du '
      'journal de caisse', () async {
    rapportPersonnalise.actif = true;
    rapportPersonnalise.parSection = {'Primaire': 60000};
    final avant = fs.adminAuditLog.length;
    final err = await fs.addEntree(
        montant: 1000,
        type: kEntreeDon,
        justification: 'x',
        rubrique: 'Autre',
        caisse: kCaisseRetenue);
    expect(err, isNull);
    expect(fs.adminAuditLog.length, avant);
    await fs.addEntree(
        montant: 1000,
        type: kEntreeDon,
        justification: 'x',
        rubrique: 'Fonctionnement');
    expect(fs.adminAuditLog.length, avant + 1);
    // Résumé du promoteur : caisse principale seulement.
    expect(fs.getTotalEntrees(), 1000);
  });

  test('CA-7 réglages cachés : enregistrement et relecture des montants des '
      'autres frais', () async {
    rapportPersonnalise.autresActif = true;
    rapportPersonnalise.parAutreFrais = {
      "frais de l'état": MontantsRapportAutreFrais(
          tout: 20000,
          parSection: {'Primaire': 18000},
          parClasse: {'Primaire|1ère': 15000}),
    };
    expect(await rapportPersonnalise.sauvegarder(), isTrue);
    final prefs = await SharedPreferences.getInstance();
    final relu = RapportPersonnalise();
    await relu.charger();
    expect(relu.autresActif, isTrue);
    expect(relu.montantAutrePour("frais de l'état", 'Primaire', '1ère'), 15000);
    expect(relu.montantAutrePour("frais de l'état", 'Primaire', '2ème'), 18000);
    expect(
        relu.montantAutrePour("frais de l'état", 'Secondaire', '1ère'), 20000);
    expect(relu.enVigueur, isFalse);
    expect(prefs.getString('rapport_personnalise_v1'), isNotNull);
  });
}
