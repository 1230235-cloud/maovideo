import 'package:drive_stream/features/updates/data/update_service.dart';
import 'package:drive_stream/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Shows Supabase setup screen when dart-define config is omitted',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: DriveStreamApp()));
    expect(find.text('Configuración de Supabase pendiente'), findsOneWidget);
  });

  test('toDeterministicVersionCode converts semver to deterministic integer',
      () {
    expect(UpdateService.toDeterministicVersionCode('1.0.3'), 10003);
    expect(UpdateService.toDeterministicVersionCode('v1.0.4'), 10004);
    expect(UpdateService.toDeterministicVersionCode('2.1.15+20115'), 20115);
  });
}
