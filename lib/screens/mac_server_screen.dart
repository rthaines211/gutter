import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/scheme.dart';

/// The Mac window's first page: the bundled server and what it needs.
class MacServerScreen extends ConsumerWidget {
  const MacServerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      Scaffold(backgroundColor: context.scheme.bg);
}
