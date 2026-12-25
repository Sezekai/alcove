import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../core/platform.dart';
import '../core/store.dart';

enum PageId {
  front('Front page'), inbox('Inbox'), library('Library'), sources('Sources'), saving('Saving'), history('History'), settings('Settings'), look('Look'), firefox('Firefox bookmarks');

  const PageId(this.label);
  final String label;
}

/// What's open to read: something from the library, or a news story.
class Reading {
  const Reading.item(this.uid, {this.post = '', this.mark = const []}) : story = false;
  const Reading.story(this.uid) : story = true, post = '', mark = const [];
  final String uid, post;
  final bool story;
  final List<String> mark;
}

class Nav extends ChangeNotifier {
  Nav._();
  static final Nav I = Nav._();
  PageId page = PageId.front;
  Reading? reading;
  final List<(PageId, Reading?)> _past = [];
  bool keys = false, log = false, bars = true, full = false, menu = true;
  String settingsAt = '';
  final Query query = Query();
  final FocusNode search = FocusNode();
  final TextEditingController searchText = TextEditingController();

  void changed() => notifyListeners();
  void _keep() {
    _past.add((page, reading));
    if (_past.length > 60) _past.removeAt(0);
  }

  void go(PageId p, {String at = ''}) {
    if (p == page && reading == null) return;
    _keep();
    page = p;
    reading = null;
    settingsAt = at;
    notifyListeners();
  }

  void open(Reading r) {
    _keep();
    reading = r;
    notifyListeners();
  }

  void close() {
    if (reading == null) return;
    reading = null;
    bars = true;
    notifyListeners();
  }

  bool get canBack => _past.isNotEmpty || reading != null;
  bool back() {
    if (keys || log) {
      keys = log = false;
      notifyListeners();
      return true;
    }
    if (_past.isEmpty) {
      if (reading == null) return false;
      close();
      return true;
    }
    final (p, r) = _past.removeLast();
    page = p;
    reading = r;
    bars = true;
    notifyListeners();
    return true;
  }

  void find([String text = '']) {
    if (page != PageId.library || reading != null) go(PageId.library);
    if (text.isNotEmpty) {
      searchText.text = text;
      query.text = text;
    }
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => search.requestFocus());
  }

  Future<void> toggleFull() async {
    if (!isDesktop) return;
    full = !full;
    await windowManager.setFullScreen(full);
    notifyListeners();
  }

  String get title {
    final r = reading;
    if (r != null && !r.story) return Store.I.item(r.uid)?.heading ?? page.label;
    return page.label;
  }
}

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
BuildContext get rootContext => navKey.currentContext!;
