import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'services/device_service.dart';
import 'ui/app_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => DeviceService()..init(),
      child: const TreeLightApp(),
    ),
  );
}

class TreeLightApp extends StatelessWidget {
  const TreeLightApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2E7D32);
    return MaterialApp(
      title: 'TreeLight',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, useMaterial3: true, brightness: Brightness.dark),
      themeMode: ThemeMode.dark, // ёлку настраивают вечером
      home: const AppShell(),
    );
  }
}
