import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../services/native_bridge.dart';
import 'files_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';

/// The three main pages and the bar that switches between them.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  int index = 0;
  final _home = GlobalKey<HomeScreenState>();
  final _files = GlobalKey<FilesScreenState>();

  @override
  void initState() {
    super.initState();
    final provider = context.read<DownloadProvider>();
    WidgetsBinding.instance.addPostFrameCallback((_) => provider.refreshAll());
    NativeBridge.listenForShares(_onShared);
    NativeBridge.initialSharedText().then((t) {
      if (t != null && t.isNotEmpty) _onShared(t);
    });
  }

  void _onShared(String text) {
    if (!mounted) return;
    setState(() => index = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _home.currentState?.handleSharedText(text));
  }

  void openTab(int i, {String? folder}) {
    setState(() => index = i);
    if (folder != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _files.currentState?.openFolder(folder));
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = context.select<DownloadProvider, int>((p) => p.jobs.where((j) => j.isActive).length);
    return Scaffold(
      body: IndexedStack(
        index: index,
        children: [
          HomeScreen(key: _home, onOpenFiles: (folder) => openTab(1, folder: folder), onOpenSettings: () => openTab(2)),
          FilesScreen(key: _files),
          const SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) {
          setState(() => index = i);
          if (i == 1) context.read<DownloadProvider>().refreshFiles();
        },
        destinations: [
          NavigationDestination(
            icon: Badge(isLabelVisible: running > 0, label: Text('$running'), child: const Icon(Icons.download_outlined)),
            selectedIcon: Badge(isLabelVisible: running > 0, label: Text('$running'), child: const Icon(Icons.download)),
            label: 'تحميل',
          ),
          const NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: 'ملفاتي'),
          const NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'الإعدادات'),
        ],
      ),
    );
  }
}
