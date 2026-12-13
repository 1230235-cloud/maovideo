import 'package:drive_stream/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Shows Supabase setup screen when dart-define config is omitted',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: DriveStreamApp()));
    expect(find.text('Configuración de Supabase pendiente'), findsOneWidget);
  });
}
