/// Small home-screen app for Even G2 glasses: connects over Bluetooth and keeps the glasses'
/// built-in dashboard filled with news, weather and calendar events.
/// The connection and data code comes from open-g2-hub (MIT, see LICENSE).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ble/lens_link.dart';
import 'hub/hub_controller.dart';
import 'logic/feeds.dart' as feedlib;
import 'logic/weather_logic.dart' as wl;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final hub = HubController();
  await hub.load();
  if (!hub.data.onboarded) {
    hub.data.onboarded = true;
    hub.data.newsConfig.feeds = ['npr', 'bbc'];
    // No location prompt until the user picks a place or turns GPS on.
    hub.data.weather.useGps = false;
    await hub.save();
  }

  // iOS pauses timers while the phone is locked, but a Bluetooth message from the glasses wakes
  // the app for a moment. Use that moment to run any refresh that is due.
  var lastTick = DateTime.now();
  hub.addListener(() {
    if (hub.status != LinkStatus.connected) return;
    final now = DateTime.now();
    if (now.difference(lastTick) < const Duration(minutes: 1)) return;
    lastTick = now;
    unawaited(hub.services.tick());
  });

  runApp(MyG2App(hub: hub));
  if (hub.data.glasses != null) unawaited(hub.connect());
}

class MyG2App extends StatelessWidget {
  const MyG2App({super.key, required this.hub});
  final HubController hub;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'My G2 Hub',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.green),
        darkTheme: ThemeData(colorSchemeSeed: Colors.green, brightness: Brightness.dark),
        home: HomePage(hub: hub),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.hub});
  final HubController hub;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  HubController get hub => widget.hub;
  final _city = TextEditingController();
  List<wl.GeoPlace> _places = [];
  bool _busy = false;

  @override
  void dispose() {
    _city.dispose();
    super.dispose();
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _do(Future<void> Function() work) async {
    setState(() => _busy = true);
    try {
      await work();
    } catch (e) {
      _say('$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find() async {
    final pair = await Navigator.of(context).push<LensPair>(MaterialPageRoute(builder: (_) => const FindPage()));
    if (pair == null) return;
    await _do(() async {
      await hub.adoptPair(pair);
      await hub.connectByUser();
    });
  }

  void _toggleFeed(String id, bool on) {
    final feeds = hub.data.newsConfig.feeds;
    if (!on && feeds.length == 1) {
      _say('Keep at least one news source.');
      return;
    }
    on ? feeds.add(id) : feeds.remove(id);
    hub.changed('news');
  }

  Future<void> _togglePhoneCalendar(bool on) => _do(() async {
        if (on && !await hub.services.calendar.requestPhonePermission()) {
          throw StateError('Calendar access was not allowed. Turn it on in iPhone Settings.');
        }
        hub.data.calendar.phoneEnabled = on;
        if (on) await hub.services.calendar.syncPhone(hub.data.calendar);
        hub.changed('calendar');
      });

  Future<void> _searchCity() => _do(() async {
        final found = await hub.services.weather.search(_city.text.trim());
        if (found.isEmpty) throw StateError('No place found with that name.');
        setState(() => _places = found);
      });

  String get _statusText => switch (hub.status) {
        LinkStatus.noGlasses => 'No glasses added yet',
        LinkStatus.disconnected => 'Not connected',
        LinkStatus.connecting => 'Connecting...',
        LinkStatus.connected => 'Connected${hub.glasses?.battery != null ? ' · ${hub.glasses!.battery}%' : ''}',
      };

  String _ago(int? unix) {
    if (unix == null || unix == 0) return 'never';
    return TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(unix * 1000)).format(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: hub,
        builder: (context, _) {
          final d = hub.data;
          final title = Theme.of(context).textTheme.titleMedium;
          return Scaffold(
            appBar: AppBar(
              title: const Text('My G2 Hub'),
              actions: [
                IconButton(
                  tooltip: 'Log',
                  icon: const Icon(Icons.article_outlined),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LogPage(hub: hub))),
                ),
              ],
              bottom: _busy
                  ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator())
                  : null,
            ),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Glasses', style: title),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_statusText),
                  subtitle: d.glasses == null ? null : Text('Pair ${d.glasses!.pairId}'),
                  trailing: switch (hub.status) {
                    LinkStatus.noGlasses => FilledButton(onPressed: _busy ? null : _find, child: const Text('Find')),
                    LinkStatus.disconnected =>
                      FilledButton(onPressed: () => _do(hub.connectByUser), child: const Text('Connect')),
                    _ => OutlinedButton(onPressed: () => _do(hub.disconnect), child: const Text('Disconnect')),
                  },
                ),
                if (d.glasses != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(onPressed: () => _do(hub.forgetGlasses), child: const Text('Remove these glasses')),
                  ),
                const Divider(height: 32),
                Text('News', style: title),
                Text('Fetched: ${_ago(d.newsCache.fetchedAt)} · Sent to glasses: ${_ago(d.newsCache.lastPushedAt)}'),
                if (hub.services.newsError != null)
                  Text(hub.services.newsError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                for (final f in feedlib.feeds.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(f.value.$1),
                    value: d.newsConfig.feeds.contains(f.key),
                    onChanged: (v) => _toggleFeed(f.key, v ?? false),
                  ),
                FilledButton.tonal(
                  onPressed: _busy ? null : () => _do(() => hub.services.refreshNews(force: true)),
                  child: const Text('Get new headlines now'),
                ),
                const Divider(height: 32),
                Text('Weather', style: title),
                Text(d.weather.place.isEmpty ? 'No place chosen' : d.weather.place),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _city,
                      decoration: const InputDecoration(labelText: 'City'),
                      onSubmitted: (_) => _searchCity(),
                    ),
                  ),
                  IconButton(tooltip: 'Search', onPressed: _busy ? null : _searchCity, icon: const Icon(Icons.search)),
                ]),
                for (final p in _places)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.label),
                    onTap: () => _do(() async {
                      final error = await hub.services.setWeatherPlace(p);
                      setState(() => _places = []);
                      if (error != null) throw StateError(error);
                    }),
                  ),
                const Divider(height: 32),
                Text('Calendar', style: title),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show my iPhone calendar'),
                  value: d.calendar.phoneEnabled,
                  onChanged: _busy ? null : _togglePhoneCalendar,
                ),
              ],
            ),
          );
        },
      );
}

/// Scans for a complete pair (left + right lens) and returns it.
class FindPage extends StatefulWidget {
  const FindPage({super.key});
  @override
  State<FindPage> createState() => _FindPageState();
}

class _FindPageState extends State<FindPage> {
  final _scanner = LensScanner();
  StreamSubscription<List<LensPair>>? _sub;
  List<LensPair> _pairs = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = _scanner.scan().listen(
      (p) {
        if (mounted) setState(() => _pairs = p);
      },
      onError: (Object e) {
        if (mounted) setState(() => _error = 'Could not search: $e');
      },
    );
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Find your glasses')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Disconnect the glasses in Mentra first, then take them out of the case and keep them close.'),
            const SizedBox(height: 16),
            if (_error != null) Text(_error!) else if (_pairs.isEmpty) const Center(child: CircularProgressIndicator()),
            for (final p in _pairs)
              Card(
                child: ListTile(
                  title: Text('Even G2, pair ${p.pairId}'),
                  subtitle: Text(p.complete
                      ? 'Both sides found'
                      : 'Found the ${p.left != null ? 'left' : 'right'} side, waiting for the other'),
                  trailing: p.complete ? const Icon(Icons.chevron_right) : null,
                  onTap: p.complete ? () => Navigator.of(context).pop(p) : null,
                ),
              ),
          ],
        ),
      );
}

/// Recent events with times, so a locked-phone test shows what ran and when.
class LogPage extends StatelessWidget {
  const LogPage({super.key, required this.hub});
  final HubController hub;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: hub,
        builder: (context, _) {
          String two(int n) => n.toString().padLeft(2, '0');
          final lines = [
            for (final l in hub.logs.reversed)
              '${two(l.at.hour)}:${two(l.at.minute)}:${two(l.at.second)}  ${l.message}',
          ];
          return Scaffold(
            appBar: AppBar(title: const Text('Log'), actions: [
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy),
                onPressed: () => Clipboard.setData(ClipboardData(text: lines.join('\n'))),
              ),
            ]),
            body: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: lines.length,
              itemBuilder: (_, i) => Text(lines[i], style: const TextStyle(fontSize: 12)),
            ),
          );
        },
      );
}
