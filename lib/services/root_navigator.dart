import 'package:flutter/widgets.dart';

/// Navigator of the main app, so services (e.g. incoming device verification
/// requests) can open screens without a BuildContext.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
