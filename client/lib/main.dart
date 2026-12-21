import 'package:material_ui/material_ui.dart';

import 'core/app_controller.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(WarpMeshApp(controller: AppController()));
}

class WarpMeshApp extends StatefulWidget {
  const WarpMeshApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<WarpMeshApp> createState() => _WarpMeshAppState();
}

class _WarpMeshAppState extends State<WarpMeshApp> {
  @override
  void initState() {
    super.initState();
    widget.controller.initialize();
  }

  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        return MaterialApp(
          title: 'WarpMesh',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: controller.themeMode,
          home: !controller.initialized
              ? const _BootSplash()
              : (controller.loggedIn
                    ? HomeShell(controller: controller)
                    : LoginScreen(controller: controller)),
        );
      },
    );
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandMark(size: 52),
            const SizedBox(height: 18),
            Text(
              'WarpMesh',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
