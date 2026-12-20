package com.peihua8858.animation;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;

public class MainActivity extends FlutterActivity {
    @Override
    public void configureFlutterEngine(FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        flutterEngine.getPlugins().add(new HlsPlayerPlugin());
        flutterEngine.getPlugins().add(new ScreenAwakePlugin());
    }
}
