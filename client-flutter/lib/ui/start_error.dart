// Запуск не удался (телефон): показываем причину — её можно прочитать или переслать снимком экрана.
import 'package:material_ui/material_ui.dart';

class StartError extends StatelessWidget {
  const StartError(this.error, {super.key});

  final String error;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: SelectableText('Приложение не запустилось\n\n$error', style: const TextStyle(fontSize: 13)),
            ),
          ),
        ),
      );
}
