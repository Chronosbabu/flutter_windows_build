import 'package:c_schollapp/app_state.dart';
import 'package:c_schollapp/services/coupure_acces.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ⛔ Coupure de l'accès à la gestion par l'administrateur EduPay.
void main() {
  setUp(() => CoupureAcces.verificationsAuto = false);

  Future<AppState> monter(WidgetTester tester) async {
    final appState = AppState();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: appState,
      child: MaterialApp(
        builder: (context, child) => GardeCoupure(child: child!),
        home: const Scaffold(body: Center(child: Text('GESTION'))),
      ),
    ));
    await tester.pumpAndSettle();
    return appState;
  }

  testWidgets('CA-1 : coupée → seul le message ; reconnectée → la gestion revient',
      (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await CoupureAcces.instance.charger();
    await monter(tester);
    expect(find.text('GESTION'), findsOneWidget);
    expect(find.text(messageCoupure), findsNothing);

    await CoupureAcces.instance.appliquer('mapendo', true);
    await tester.pumpAndSettle();
    expect(find.text(messageCoupure), findsOneWidget);
    expect(find.text('GESTION'), findsNothing);

    await CoupureAcces.instance.appliquer('MAPENDO', false);
    await tester.pumpAndSettle();
    expect(find.text('GESTION'), findsOneWidget);
    expect(find.text(messageCoupure), findsNothing);
  });

  testWidgets('CA-2 : la coupure est retenue au redémarrage (sans internet)',
      (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await CoupureAcces.instance.charger();
    await CoupureAcces.instance.appliquer('MAPENDO', true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('coupure_acces_code_ecole'), 'MAPENDO');

    // « redémarrage » : on relit ce qui est enregistré sur l'ordinateur.
    await CoupureAcces.instance.charger();
    await monter(tester);
    expect(find.text(messageCoupure), findsOneWidget);
    await CoupureAcces.instance.appliquer('MAPENDO', false);
  });

  testWidgets("CA-3 : la reconnexion d'une AUTRE école ne débloque pas",
      (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await CoupureAcces.instance.charger();
    await CoupureAcces.instance.appliquer('MAPENDO', true);
    await monter(tester);
    await CoupureAcces.instance.appliquer('AUTRE', false);
    await tester.pumpAndSettle();
    expect(find.text(messageCoupure), findsOneWidget);
    await CoupureAcces.instance.appliquer('MAPENDO', false);
  });

  testWidgets("CA-4 : écran de connexion (aucune école) → reste bloqué",
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await CoupureAcces.instance.charger();
    await CoupureAcces.instance.appliquer('MAPENDO', true);
    await monter(tester);
    expect(find.text(messageCoupure), findsOneWidget);
    await CoupureAcces.instance.appliquer('MAPENDO', false);
  });

  testWidgets('CA-5 : refus du serveur (X-Access-Cut) → coupure immédiate',
      (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await CoupureAcces.instance.charger();
    await monter(tester);
    CoupureAcces.instance.signalerRefusServeur(
        Uri.parse('https://jsinf.onrender.com/restore?school_code=MAPENDO'));
    await tester.pumpAndSettle();
    expect(find.text(messageCoupure), findsOneWidget);
    await CoupureAcces.instance.appliquer('MAPENDO', false);
  });
}
