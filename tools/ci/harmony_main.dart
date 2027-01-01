import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sample = await rootBundle.loadString('assets/sample/edition.json');
  final edition = jsonDecode(sample) as Map<String, dynamic>;
  final home = edition['home'] as Map<String, dynamic>;
  final items = (home['items'] as List).cast<Map<String, dynamic>>();

  runApp(
    MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('潮迹 · 鸿蒙实验 · 合成样刊')),
        body: ListView(
          children: [
            for (final item in items)
              ListTile(
                title: Text(item['title'] as String),
                subtitle: Text(item['summary'] as String),
              ),
          ],
        ),
      ),
    ),
  );
}
