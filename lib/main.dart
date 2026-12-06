import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/probe.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:cctv_animation/features/home/home_page.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final form = await DeviceFormDetector.detect();
  runApp(CctvAnimationApp(form: form));
}

class CctvAnimationApp extends StatelessWidget {
  const CctvAnimationApp({
    super.key,
    this.resolver,
    this.favorites,
    this.sources,
    this.prober,
    this.form,
  });

  final CctvResolver? resolver;
  final FavoritesStore? favorites;
  final SourceStore? sources;
  final SourceProber? prober;
  final AppForm? form;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF176B87),
      brightness: Brightness.dark,
    );
    return AppFormScope(
      form: form ?? const AppForm(),
      child: MaterialApp(
        title: '动画剧场',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: scheme,
          scaffoldBackgroundColor: Colors.black,
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.transparent,
            foregroundColor: Colors.white,
            elevation: 0,
            centerTitle: false,
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
          ),
          bottomSheetTheme: const BottomSheetThemeData(
            backgroundColor: kPanel,
            modalBackgroundColor: kPanel,
          ),
        ),
        home: HomePage(
          resolver: resolver,
          favorites: favorites,
          sources: sources,
          prober: prober,
        ),
      ),
    );
  }
}
