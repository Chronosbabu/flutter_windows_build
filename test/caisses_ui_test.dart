import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';
import 'package:c_schollapp/screens/repartition_screen.dart';
import 'package:c_schollapp/screens/caisse_vues_screen.dart';
import 'package:c_schollapp/screens/depenses_rubrique_mois_screen.dart';
import 'package:c_schollapp/screens/report_generation_screen.dart';

// ============================================================================
// Affichage des écrans des caisses (aucune erreur de mise en page).
// ============================================================================
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final String tempDir =
      Directory.systemTemp.createTempSync('schollapp_caisses_ui_').path;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProviderChannel, (MethodCall call) async {
    if (call.method == 'getApplicationDocumentsDirectory') return tempDir;
    return null;
  });

  late FraisScolaires fs;

  Future<void> preparer() async {
    SharedPreferences.setMockInitialValues({});
    rapportPersonnalise.actif = true;
    rapportPersonnalise.parSection = {'Primaire': 60000};
    rapportPersonnalise.parClasse = {};
    rapportPersonnalise.autresActif = true;
    fs = FraisScolaires();
    fs.config.sections = ['Primaire', 'Secondaire'];
    fs.config.classesBySection = {
      'Primaire': ['1ère', '2ème'],
      'Secondaire': ['7ème'],
    };
    fs.config.feesBySection = {'Primaire': 65000, 'Secondaire': 80000};
    fs.config.administrations = [
      Administration(nom: 'Fonctionnement', pourcentage: 60),
      Administration(nom: 'Construction', pourcentage: 40),
    ];
    final debut = int.parse(fs.currentYear.split('-').first);
    final e1 = Eleve(
        id: 'E1',
        nom: 'Kalala',
        postNom: 'Mbuyi',
        prenom: 'Jean',
        classe: '1ère',
        section: 'Primaire');
    e1.paid['Septembre'] = 65000;
    e1.transactions
        .add({'mois': 'Septembre', 'amount': 65000, 'date': '$debut-09-10'});
    final e2 = Eleve(
        id: 'E2',
        nom: 'Ilunga',
        postNom: '',
        prenom: 'Marie',
        classe: '7ème',
        section: 'Secondaire');
    fs.currentData.eleves.addAll([e1, e2]);
    final etat = AutreFrais(id: 'F1', nom: "Frais de l'État", montant: 30000);
    fs.autresFrais.add(etat);
    fs.autresFraisAdministrations = [
      AutreFraisAdministration(id: 'A', nom: 'Inspection', pourcentage: 70),
    ];
    rapportPersonnalise.parAutreFrais = {
      "frais de l'état": MontantsRapportAutreFrais(tout: 25000),
    };
    // Les écrans relisent les réglages enregistrés : on les enregistre.
    await rapportPersonnalise.sauvegarder();
    await fs.payAutreFrais(frais: etat, eleve: e1, montantSaisi: 30000);
    await fs.payAutreFrais(frais: etat, eleve: e2, montantSaisi: 30000);
    await fs.addDepense(
        motif: 'Transport',
        montant: 5000,
        rubrique: 'Inspection',
        caisse: kCaisseAutresFrais);
    await fs.addDepense(
        motif: 'Achat',
        montant: 1000,
        rubrique: 'Minerval — argent retenu',
        caisse: kCaisseRetenue);
  }

  Future<void> afficher(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
  }

  testWidgets('UI-1 Répartition : les trois caisses s\'affichent',
      (tester) async {
    await tester.runAsync(preparer);
    for (final c in kToutesCaisses) {
      await afficher(
          tester,
          RepartitionScreen(
            key: ValueKey(c),
            fraisScolaires: fs,
            caisseInitiale: c,
            argentRetenuDeverrouille: true,
          ));
      expect(find.text("Caisse à afficher"), findsOneWidget);
    }
    // Caisse Autres frais : 50 000 FC (montants du rapport 25 000 × 2).
    await afficher(
        tester,
        RepartitionScreen(
            key: const ValueKey('af'),
            fraisScolaires: fs,
            caisseInitiale: kCaisseAutresFrais));
    expect(find.text("50000 FC"), findsOneWidget);
    // Argent retenu sans mot de passe : retour à la caisse principale.
    await afficher(
        tester,
        RepartitionScreen(
            key: const ValueKey('ret'),
            fraisScolaires: fs,
            caisseInitiale: kCaisseRetenue));
    expect(find.text("Répartition par Administration"), findsOneWidget);
  });

  testWidgets('UI-2 écrans des caisses Autres frais et Argent retenu',
      (tester) async {
    await tester.runAsync(preparer);
    for (final c in [kCaisseAutresFrais, kCaisseRetenue]) {
      await afficher(tester,
          MouvementsCaisseScreen(fraisScolaires: fs, caisse: c, parJour: false));
      await afficher(tester,
          MouvementsCaisseScreen(fraisScolaires: fs, caisse: c, parJour: true));
      await afficher(
          tester, RepartitionCaisseSectionsScreen(fraisScolaires: fs, caisse: c));
      await afficher(
          tester, EvolutionCaisseScreen(fraisScolaires: fs, caisse: c));
      await afficher(
          tester, DepensesRubriqueMoisScreen(fraisScolaires: fs, caisse: c));
    }
  });

  testWidgets('UI-3 fenêtre cachée : onglet Autres frais et argent retenu',
      (tester) async {
    await tester.runAsync(preparer);
    await afficher(tester, ReportGenerationScreen(fraisScolaires: fs));
    final titre = find.text("Générer un Rapport PDF");
    for (var i = 0; i < 3; i++) {
      await tester.tap(titre);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.text("Accès protégé"), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, kMotDePasseRapportPersonnalise);
    await tester.tap(find.text("Valider"));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text("Montants affichés sur le rapport"), findsOneWidget);
    expect(find.text("Argent retenu de l'année (enregistré)"), findsOneWidget);

    await tester.tap(find.text("Autres frais"));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text("Activer les montants des autres frais"), findsOneWidget);
  });
}
