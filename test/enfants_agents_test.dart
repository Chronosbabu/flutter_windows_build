import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

// Enfants des agents : leur argent est déposé à l'administration. Ils restent
// dans la liste des élèves mais ne comptent dans AUCUN total de la caisse.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final String tempDir =
      Directory.systemTemp.createTempSync('schollapp_agents_test_').path;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProviderChannel, (MethodCall call) async {
    if (call.method == 'getApplicationDocumentsDirectory') return tempDir;
    return null;
  });

  late FraisScolaires fs;
  late Eleve normal;
  late Eleve agent;

  Eleve nouvelEleve(String id) => Eleve(
    id: id,
    nom: 'Eleve$id',
    postNom: '',
    prenom: '',
    classe: '1ère',
    section: 'Primaire',
  );

  setUp(() {
    fs = FraisScolaires();
    fs.config.sections = ['Primaire'];
    fs.config.feesBySection = {'Primaire': 30000};
    normal = nouvelEleve('N1');
    agent = nouvelEleve('A1');
    fs.currentData.eleves.addAll([normal, agent]);
    fs.handlePayment(normal, 'Septembre', 30000);
    fs.handlePayment(agent, 'Septembre', 30000);
  });

  test("l'argent d'un enfant d'agent sort de tous les totaux de la caisse",
      () async {
    expect(fs.getYearTotalCollected(), 60000);
    await fs.definirEnfantAgent(agent,
        actif: true, agentNom: 'M. Kabamba', agentFonction: 'Enseignant(e)');

    expect(fs.getYearTotalCollected(), 30000);
    expect(fs.getTotalBySection()['Primaire'], 30000);
    expect(fs.getTotalByClass()['Primaire - 1ère'], 30000);
    expect(fs.getMonthlyEvolution().first, 30000);
    expect(fs.getStudentsBySection('Primaire').map((e) => e.id), ['N1']);
    // Toujours dans la liste des élèves.
    expect(fs.currentData.eleves.length, 2);

    final resume = fs.computePromoterSummary();
    expect(resume['totalStudents'], 2);
  });

  test('confirmer des mois : reçu normal, mais pas dans la caisse', () async {
    await fs.definirEnfantAgent(agent, actif: true, agentNom: 'M. K');
    final txs = await fs.confirmerMoisEnfantAgent(
        agent, ['Novembre', 'Octobre'],
        date: DateTime(2026, 11, 3));
    expect(txs.length, 2);
    expect(txs.map((t) => t['mois']), ['Octobre', 'Novembre']);
    expect(txs.every((t) => t['enfantAgent'] == true), isTrue);
    expect(txs.every((t) => t['date'] == '2026-11-03'), isTrue);
    expect(agent.paid['Octobre'], 30000);
    expect(agent.paid['Novembre'], 30000);
    expect(fs.getYearTotalCollected(), 30000);

    final s = fs.situationEnfantAgent(
        agent, ['Septembre', 'Octobre', 'Novembre']);
    expect(s.enOrdre, isTrue);
    expect(s.paye, 90000);

    final s2 = fs.situationEnfantAgent(agent, ['Decembre']);
    expect(s2.enOrdre, isFalse);
    expect(s2.moisNonPayes, ['Decembre']);
  });

  test('confirmer un montant : réparti depuis le premier mois non soldé',
      () async {
    await fs.definirEnfantAgent(agent, actif: true);
    final txs = await fs.confirmerMontantEnfantAgent(agent, 45000);
    expect(txs.map((t) => t['mois']), ['Octobre', 'Novembre']);
    expect(agent.paid['Octobre'], 30000);
    expect(agent.paid['Novembre'], 15000);
    final s = fs.situationEnfantAgent(agent, ['Octobre', 'Novembre']);
    expect(s.moisPartiels, ['Novembre']);
    expect(fs.getYearTotalCollected(), 30000);
  });

  test("listes d'ordre générales sans enfants d'agents, listes propres à eux",
      () async {
    await fs.definirEnfantAgent(agent, actif: true);
    final pasEnOrdre =
    fs.getStudentsByOrderStatus(mois: 'Octobre', enOrdre: false);
    expect(pasEnOrdre.map((e) => e.id), ['N1']);

    final multi = fs.getStudentsByOrderStatusMulti(
        mois: ['Octobre'], enOrdre: false, tousLesMois: true);
    expect(multi.map((m) => m.eleve.id), ['N1']);

    final agentsPasEnOrdre = fs.situationsEnfantsAgents(
        mois: ['Octobre'], filtre: FiltreOrdreAgents.pasEnOrdre);
    expect(agentsPasEnOrdre.map((s) => s.eleve.id), ['A1']);
    final agentsEnOrdre = fs.situationsEnfantsAgents(
        mois: ['Septembre'], filtre: FiltreOrdreAgents.enOrdre);
    expect(agentsEnOrdre.map((s) => s.eleve.id), ['A1']);
  });

  test('annulation directe', () async {
    await fs.definirEnfantAgent(agent, actif: true);
    final txs = await fs.confirmerMoisEnfantAgent(agent, ['Octobre']);
    await fs.annulerPaiementEnfantAgent(eleve: agent, transaction: txs.first);
    expect(agent.paid['Octobre'] ?? 0, 0);
    expect(agent.transactions.any((t) => t['mois'] == 'Octobre'), isFalse);
  });

  test("autres frais d'un enfant d'agent hors caisse", () async {
    final frais = AutreFrais(id: 'F1', nom: 'Frais État', montant: 10000);
    fs.autresFrais.add(frais);
    await fs.payAutreFrais(frais: frais, eleve: normal);
    await fs.definirEnfantAgent(agent, actif: true);
    await fs.payAutreFrais(frais: frais, eleve: agent);

    expect(fs.getTotalPaidForAutreFrais(frais), 10000);
    expect(fs.totalAutresFraisEnfantAgent(agent), 10000);
    expect(fs.getAutresFraisPaiementsPourPeriode('year').length, 1);
    final resume = fs.computePromoterSummary();
    expect(resume.toString().contains('20000'), isFalse);

    final p = fs.paiementsAutresFraisEnfantAgent(agent).first;
    await fs.annulerAutreFraisEnfantAgent(eleve: agent, paiement: p);
    expect(fs.totalAutresFraisEnfantAgent(agent), 0);
  });

  test('retirer la marque : l\'argent revient dans la caisse', () async {
    await fs.definirEnfantAgent(agent, actif: true, agentNom: 'X');
    expect(fs.getYearTotalCollected(), 30000);
    await fs.definirEnfantAgent(agent, actif: false);
    expect(agent.agentNom, '');
    expect(fs.getYearTotalCollected(), 60000);
  });

  test('JSON : marque gardée, élèves ordinaires inchangés', () async {
    await fs.definirEnfantAgent(agent,
        actif: true, agentNom: 'M. K', agentFonction: 'Secrétaire');
    expect(normal.toJson().containsKey('enfantAgent'), isFalse);
    expect(normal.toJson().containsKey('agentNom'), isFalse);
    final copie = Eleve.fromJson(agent.toJson());
    expect(copie.enfantAgent, isTrue);
    expect(copie.agentNom, 'M. K');
    expect(copie.agentFonction, 'Secrétaire');
  });
}
