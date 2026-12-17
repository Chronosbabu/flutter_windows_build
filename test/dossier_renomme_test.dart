import 'dart:convert';
import 'dart:io';

import 'package:c_schollapp/services/reparation_reglages.dart';
import 'package:flutter_test/flutter_test.dart';

/// Version du 2026-12-16 : le nom du programme Windows avait changé, les
/// réglages allaient dans « EduPay School RDC » au lieu de « c_schollapp ».
void main() {
  late Directory racine;
  late Directory bon;
  late Directory renomme;
  Map<String, dynamic> lire(File f) =>
      json.decode(f.readAsStringSync()) as Map<String, dynamic>;

  setUp(() {
    racine = Directory.systemTemp.createTempSync('renomme_');
    bon = Directory('${racine.path}/c_schollapp')..createSync();
    renomme = Directory('${racine.path}/${ReparationReglages.dossierRenomme}')
      ..createSync();
  });
  tearDown(() => racine.deleteSync(recursive: true));

  test('DR-1 anciens réglages gardés, manquants et jeton repris', () async {
    File('${bon.path}/shared_preferences.json').writeAsStringSync(json.encode({
      'flutter.schoolCode': 'CSA2025',
      'flutter.rapport_personnalise_v1': '{"ancien":1}',
      'flutter.deviceToken': 'vieux',
    }));
    File('${renomme.path}/shared_preferences.json').writeAsStringSync(
        json.encode({
      'flutter.schoolCode': 'CSA2025',
      'flutter.rapport_personnalise_v1': '{}',
      'flutter.deviceToken': 'neuf',
      'flutter.nouveau': true,
    }));
    await ReparationReglages.recupererDossierRenomme(bon);
    final r = lire(File('${bon.path}/shared_preferences.json'));
    expect(r['flutter.rapport_personnalise_v1'], '{"ancien":1}');
    expect(r['flutter.deviceToken'], 'neuf');
    expect(r['flutter.nouveau'], true);
    expect(File('${renomme.path}/shared_preferences.json').existsSync(), false);
    expect(
        renomme.listSync().any((e) =>
            e.path.contains('shared_preferences.recupere_')),
        true);
  });

  test('DR-2 PC installé seulement avec la version fautive : tout repris',
      () async {
    final data = {'flutter.schoolCode': 'X1', 'flutter.backupPassword': 'p'};
    File('${renomme.path}/shared_preferences.json')
        .writeAsStringSync(json.encode(data));
    await ReparationReglages.recupererDossierRenomme(bon);
    expect(lire(File('${bon.path}/shared_preferences.json')), data);
  });

  test('DR-3 rien à reprendre : rien ne change', () async {
    final data = {'flutter.schoolCode': 'X1'};
    File('${bon.path}/shared_preferences.json')
        .writeAsStringSync(json.encode(data));
    await ReparationReglages.recupererDossierRenomme(bon);
    expect(lire(File('${bon.path}/shared_preferences.json')), data);
  });
}
