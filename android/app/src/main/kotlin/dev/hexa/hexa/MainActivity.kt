package dev.hexa.hexa

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var offlineStructure: OfflineStructureChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        offlineStructure = OfflineStructureChannel(flutterEngine.dartExecutor.binaryMessenger, assets)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        offlineStructure?.close()
        offlineStructure = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
