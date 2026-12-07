import 'dart:ui';

import 'package:eme_app_sdk/eme_app_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat/chat_screen.dart';
import 'config.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DioUtil.init();
  await OpenI().initialize({
    'mediadb': SalesbotConfig.mediaDb,
    'siteroot': SalesbotConfig.siteRoot,
    'catalogid': 'site/catalog',
  });
  runApp(const ProviderScope(child: SalesbotApp()));
}

/// Keeps the UI from stretching on wide viewports.
const double _maxAppWidth = 600;

class SalesbotApp extends StatelessWidget {
  const SalesbotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: SalesbotConfig.botName,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        FlutterQuillLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: {
          PointerDeviceKind.mouse,
          PointerDeviceKind.touch,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      builder: (context, child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxAppWidth),
          child: ClipRect(child: child),
        ),
      ),
      home: const ChatScreen(),
    );
  }
}
