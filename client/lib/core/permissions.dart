const List<String> workbenchCapabilities = [
  'device.view',
  'terminal',
  'agent',
  'desktop',
  'files',
  'browser',
  'media',
];

String capabilityLabel(String capability) {
  switch (capability) {
    case 'device.view':
      return '查看设备';
    case 'terminal':
      return '终端';
    case 'agent':
      return 'Agent';
    case 'desktop':
      return '远程桌面';
    case 'files':
      return '文件（读写）';
    case 'browser':
      return '打开网页';
    case 'media':
      return '媒体播放';
    default:
      return capability;
  }
}

String roleLabel(String role) => role == 'admin' ? 'Owner' : 'Operator';
