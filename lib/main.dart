import 'package:material_ui/material_ui.dart';

import 'app.dart';

export 'dialogs/settings_dialog.dart' show SettingsDialog;
export 'screens/storage_home_page.dart' show StorageHomePage;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CloudStorageApp());
}
