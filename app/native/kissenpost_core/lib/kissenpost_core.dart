/// Brücke zum Rust-Kern (`core/`) und zum Schlüsselspeicher des Geräts.
///
/// Der Kern spricht JSON über eine einzige C-Funktion (siehe core/src/ffi.rs). Hier steckt
/// bewusst keine Logik: Verschlüsselung und Protokoll leben ausschließlich in Rust.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

class CoreException implements Exception {
  const CoreException(this.code);

  /// Stabiler Fehlercode aus dem Kern, z. B. `decrypt`, `state`, `forbidden`.
  final String code;

  @override
  String toString() => 'CoreException($code)';
}

abstract class Core {
  /// Führt einen Befehl aus und gibt den Inhalt von `ok` zurück. Wirft [CoreException].
  Object? call(Map<String, Object?> cmd);
}

/// Ein weiterer Speicher im selben Kern, z. B. der getrennte Bereich für Vertraute.
/// Jeder Platz hat eine eigene Datei, eine eigene Identität und eine eigene Gruppe.
class SlotCore implements Core {
  const SlotCore(this.inner, this.slot);

  final Core inner;
  final String slot;

  @override
  Object? call(Map<String, Object?> cmd) => inner.call({...cmd, 'slot': slot});
}

typedef _AllocC = Pointer<Uint8> Function(IntPtr);
typedef _AllocD = Pointer<Uint8> Function(int);
typedef _FreeC = Void Function(Pointer<Uint8>, IntPtr);
typedef _FreeD = void Function(Pointer<Uint8>, int);
typedef _CallC = Pointer<Uint8> Function(Pointer<Uint8>, IntPtr, Pointer<IntPtr>);
typedef _CallD = Pointer<Uint8> Function(Pointer<Uint8>, int, Pointer<IntPtr>);

class NativeCore implements Core {
  NativeCore._(DynamicLibrary lib)
      : _alloc = lib.lookupFunction<_AllocC, _AllocD>('kp_alloc'),
        _free = lib.lookupFunction<_FreeC, _FreeD>('kp_free'),
        _call = lib.lookupFunction<_CallC, _CallD>('kp_call');

  /// Lädt die mit der App ausgelieferte Bibliothek. [path] nur für Tests auf dem Entwicklungsrechner.
  factory NativeCore.open([String? path]) {
    if (path != null) return NativeCore._(DynamicLibrary.open(path));
    if (Platform.isAndroid) return NativeCore._(DynamicLibrary.open('libkissenpost_core.so'));
    if (Platform.isIOS) return NativeCore._(DynamicLibrary.open('kissenpost_core.framework/kissenpost_core'));
    throw UnsupportedError('Diese Plattform wird noch nicht unterstützt');
  }

  final _AllocD _alloc;
  final _FreeD _free;
  final _CallD _call;

  @override
  Object? call(Map<String, Object?> cmd) {
    final request = utf8.encode(jsonEncode(cmd));
    final input = _alloc(request.length);
    final outLen = _alloc(8).cast<IntPtr>();
    try {
      input.asTypedList(request.length).setAll(0, request);
      final output = _call(input, request.length, outLen);
      if (output.address == 0) throw const CoreException('internal');
      final length = outLen.value;
      try {
        final response = jsonDecode(utf8.decode(output.asTypedList(length))) as Map<String, dynamic>;
        final error = response['error'];
        if (error is String) throw CoreException(error);
        return response['ok'];
      } finally {
        // Rust überschreibt den Puffer vor dem Freigeben
        _free(output, length);
      }
    } finally {
      _free(input, request.length);
      _free(outLen.cast<Uint8>(), 8);
    }
  }
}

/// Dinge, die nur das Betriebssystem kann: Speicherort und Schlüsselspeicher
/// (Android Keystore, iOS-Schlüsselbund, jeweils nur auf diesem Gerät).
class KpPlatform {
  static const _channel = MethodChannel('kissenpost/platform');

  /// Privater Ordner der App, von Geräte-Backups ausgeschlossen.
  static Future<String> dataDir() async => (await _channel.invokeMethod<String>('dataDir'))!;

  static Future<String?> loadKey() => _channel.invokeMethod<String>('loadKey');

  static Future<void> saveKey(String key) => _channel.invokeMethod<void>('saveKey', {'key': key});

  static Future<void> deleteKey() => _channel.invokeMethod<void>('deleteKey');

  /// Fragt nach der Erlaubnis für Mitteilungen und liefert das Push-Token dieses Geräts.
  /// `null`: abgelehnt, nicht eingerichtet oder gerade nicht erreichbar.
  static Future<String?> pushRegister() async {
    try {
      return await _channel.invokeMethod<String>('pushRegister').timeout(const Duration(seconds: 20));
    } on Exception {
      return null;
    }
  }

  /// Ob das Gerät Fingerabdruck oder Gesichtserkennung eingerichtet hat.
  static Future<bool> biometricAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('biometricAvailable') ?? false;
    } on Exception {
      return false;
    }
  }

  /// Zeigt den Dialog des Systems. `true` nur, wenn die Person erkannt wurde.
  static Future<bool> authenticate() async {
    try {
      return await _channel.invokeMethod<bool>('authenticate') ?? false;
    } on Exception {
      return false;
    }
  }

  /// Lässt die Person einen Ort wählen und speichert dort eine Datei. `false`: abgebrochen.
  static Future<bool> saveFile(String name, Uint8List data) async {
    try {
      return await _channel.invokeMethod<bool>('saveFile', {'name': name, 'data': data}) ?? false;
    } on Exception {
      return false;
    }
  }

  /// Lässt die Person eine Datei wählen und liefert ihren Inhalt. `null`: abgebrochen oder zu groß.
  static Future<Uint8List?> pickFile() async {
    try {
      return await _channel.invokeMethod<Uint8List>('pickFile');
    } on Exception {
      return null;
    }
  }

  /// Entfernt die angezeigten Mitteilungen, sobald die App offen ist.
  static Future<void> clearNotifications() async {
    try {
      await _channel.invokeMethod<void>('clearNotifications');
    } on Exception {
      // nicht wichtig
    }
  }
}
