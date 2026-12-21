import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:warpmesh_workbench/core/app_controller.dart';
import 'package:warpmesh_workbench/core/models.dart';
import 'package:warpmesh_workbench/core/update_service.dart';
import 'package:warpmesh_workbench/screens/login_screen.dart';
import 'package:warpmesh_workbench/theme/app_theme.dart';

void main() {
  test('ServerDevice parses online capabilities and platform labels', () {
    final device = ServerDevice.fromJson({
      'id': 'dev-1',
      'name': 'macbook',
      'hostname': 'macbook.local',
      'os': 'darwin',
      'arch': 'arm64',
      'online': true,
      'forwardPolicy': 'restricted',
      'lanIPs': ['192.168.1.10'],
      'version': '0.2.0',
      'capabilities': {
        'terminal': true,
        'files': true,
        'desktop': false,
        'agents': true,
        'screenMedia': false,
        'browser': true,
        'media': true,
      },
    });
    expect(device.name, 'macbook');
    expect(device.platformAndArch, 'macOS · ARM64');
    expect(device.online, isTrue);
    expect(device.capabilities.agents, isTrue);
    expect(device.capabilityLabels, containsAll(['终端', 'Agent', '文件']));
  });

  test('UserAccount parses grants and owner role', () {
    final user = UserAccount.fromJson({
      'id': 2,
      'username': 'alice',
      'role': 'operator',
      'deviceIds': ['dev-1'],
      'grants': [
        {
          'deviceId': 'dev-1',
          'capabilities': ['device.view', 'agent', 'files.read'],
        },
      ],
    });
    expect(user.isOwner, isFalse);
    expect(user.grants, hasLength(1));
    expect(user.grants.first.capabilities, contains('agent'));
  });

  test('compareVersions handles v prefix and numeric parts', () {
    expect(compareVersions('v1.2.0', '1.1.9'), 1);
    expect(compareVersions('v1.0.0', '1.0.0+1'), 0);
    expect(compareVersions('1.0.0', 'v1.0.1'), -1);
  });

  testWidgets('Login screen renders modern brand and form', (tester) async {
    final controller = AppController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: LoginScreen(controller: controller),
      ),
    );
    expect(find.text('WarpMesh'), findsOneWidget);
    expect(find.text('你的设备，一个工作台'), findsOneWidget);
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('进入工作台'), findsOneWidget);
  });
}
