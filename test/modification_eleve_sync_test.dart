// ============================================================================
// MODIFICATION D'UN ÉLÈVE (nom, classe) PUIS SYNCHRONISATION
// Avant : un nom corrigé créait un doublon (ancien nom + nouveau nom, deux
// matricules) et un changement de classe était annulé par le serveur.
// Aucun fichier de vraies données : tout est écrit dans un dossier temporaire.
// ============================================================================
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

late String dossier;
const annee = '2025-2026';

Eleve eleve(String id,
        {String nom = 'KABONGO',
        String classe = '5',
        String prenom = 'Jean'}) =>
    Eleve(
      id: id,
      nom: nom,
      postNom: 'MUKENDI',
      prenom: prenom,
      classe: classe,
      section: 'Primaire',
    );

Map<String, dynamic> serveur(List<Eleve> eleves) => {
      'currentYear': annee,
      'history': {
        annee: {'eleves': eleves.map((e) => e.toJson()).toList()},
      },
    };

/// École déjà synchronisée une fois avec le serveur (la « base » est connue).
Future<FraisScolaires> ecoleSynchronisee(Eleve e) async {
  final fs = FraisScolaires();
  fs.currentYear = annee;
  fs.config.sections = ['Primaire'];
  fs.config.classesBySection['Primaire'] = ['5', '6'];
  fs.history[annee] = fs.currentData;
  fs.currentData.eleves.add(Eleve.fromJson(e.toJson()));
  await fs.mergeRestoredData(serveur([e]));
  return fs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canal, (MethodCall call) async => dossier);

  setUp(() {
    dossier = Directory.systemTemp.createTempSync('modif_eleve_').path;
  });

  test('nom corrigé sur cet ordinateur : pas de doublon, nouveau nom gardé',
      () async {
    final fs = await ecoleSynchronisee(eleve('E001'));
    fs.currentData.eleves.single.nom = 'KABANGO';

    await fs.mergeRestoredData(serveur([eleve('E001')]));

    final l = fs.currentData.eleves;
    expect(l.length, 1);
    expect(l.single.id, 'E001');
    expect(l.single.nom, 'KABANGO');
  });

  test('nom ET classe changés : pas de doublon, tout est gardé', () async {
    final fs = await ecoleSynchronisee(eleve('E002'));
    fs.currentData.eleves.single
      ..nom = 'TSHIBANDA'
      ..prenom = 'Paul'
      ..classe = '6';

    await fs.mergeRestoredData(serveur([eleve('E002')]));

    final l = fs.currentData.eleves;
    expect(l.length, 1);
    expect(l.single.id, 'E002');
    expect(l.single.nom, 'TSHIBANDA');
    expect(l.single.classe, '6');
  });

  test('classe changée sur cet ordinateur : le serveur ne l\'annule plus',
      () async {
    final fs = await ecoleSynchronisee(eleve('E003'));
    fs.currentData.eleves.single.classe = '6';

    await fs.mergeRestoredData(serveur([eleve('E003')]));

    expect(fs.currentData.eleves.single.classe, '6');
  });

  test('classe changée sur un autre ordinateur : elle est reprise', () async {
    final fs = await ecoleSynchronisee(eleve('E004'));

    await fs.mergeRestoredData(serveur([eleve('E004', classe: '6')]));

    expect(fs.currentData.eleves.single.classe, '6');
  });

  test('classe changée des deux côtés : cet ordinateur gagne, avec avertissement',
      () async {
    final fs = await ecoleSynchronisee(eleve('E005'));
    fs.config.subClassesByClasse['Primaire|6'] = ['A', 'B'];
    fs.currentData.eleves.single.classe = '6 A';

    await fs.mergeRestoredData(serveur([eleve('E005', classe: '6 B')]));

    expect(fs.currentData.eleves.single.classe, '6 A');
  });

  test('vrai conflit (même ID jamais synchronisé, enfants différents) : '
      'toujours séparés', () async {
    final fs = FraisScolaires();
    fs.currentYear = annee;
    fs.config.sections = ['Primaire'];
    fs.history[annee] = fs.currentData;
    fs.currentData.eleves.add(eleve('Z999', nom: 'LUMBALA', prenom: 'Marie'));

    await fs.mergeRestoredData(serveur([eleve('Z999')]));

    final l = fs.currentData.eleves;
    expect(l.length, 2);
    expect(l.where((e) => e.id == 'Z999').single.nom, 'KABONGO');
    expect(l.where((e) => e.nom == 'LUMBALA').single.id, isNot('Z999'));
  });
}
