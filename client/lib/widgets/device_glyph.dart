import 'package:material_ui/material_ui.dart';

import '../core/models.dart';

class DeviceGlyph extends StatelessWidget {
  const DeviceGlyph({super.key, required this.device, this.size = 44});

  final ServerDevice device;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (device.os.toLowerCase()) {
      'darwin' => Icons.laptop_mac_rounded,
      'windows' => Icons.desktop_windows_rounded,
      'linux' => Icons.terminal_rounded,
      'android' => Icons.phone_android_rounded,
      _ => Icons.devices_other_rounded,
    };
    final tint = switch (device.os.toLowerCase()) {
      'darwin' => const Color(0xFF64748B),
      'windows' => const Color(0xFF2563EB),
      'linux' => const Color(0xFFEA580C),
      'android' => const Color(0xFF16A34A),
      _ => scheme.primary,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: tint.withValues(alpha: 0.22)),
      ),
      child: Icon(icon, color: tint, size: size * 0.5),
    );
  }
}
