// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// THESTIA-PATCH (18.12.2026): The returned XFile is file-backed (it reads
// from the cache copy at `path`) instead of holding the whole file in
// memory (`XFile.fromData(file.bytes, ...)` allocated the complete file
// size and crashed with OutOfMemoryError on 1.1 GB GGUF models). The tests
// therefore use real temp files: `readAsBytes` and `length` must come from
// the file on disk.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector_android/src/file_selector_android.dart';
import 'package:file_selector_android/src/file_selector_api.g.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'file_selector_android_test.mocks.dart';

@GenerateMocks(<Type>[FileSelectorApi])
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FileSelectorAndroid plugin;
  late MockFileSelectorApi mockApi;
  late Directory temp;

  setUp(() {
    mockApi = MockFileSelectorApi();
    plugin = FileSelectorAndroid(api: mockApi);
    temp = Directory.systemTemp.createTempSync('file_selector_android_test');
  });

  tearDown(() {
    if (temp.existsSync()) {
      temp.deleteSync(recursive: true);
    }
  });

  /// Writes a real file of [laenge] bytes and returns its path.
  String schreibeDatei(String name, int laenge) {
    final File datei = File('${temp.path}${Platform.pathSeparator}$name');
    datei.writeAsBytesSync(Uint8List(laenge));
    return datei.path;
  }

  test('registered instance', () {
    FileSelectorAndroid.registerWith();
    expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
  });

  group('openFile', () {
    test('passes the accepted type groups correctly', () async {
      final String pfad = schreibeDatei('name.txt', 30);
      when(
        mockApi.openFile(
          'some/path/',
          argThat(
            isA<FileTypes>()
                .having(
                  (FileTypes types) => types.mimeTypes,
                  'mimeTypes',
                  <String>['text/plain', 'image/jpg'],
                )
                .having(
                  (FileTypes types) => types.extensions,
                  'extensions',
                  <String>['txt', 'jpg'],
                ),
          ),
        ),
      ).thenAnswer(
        (_) => Future<FileResponse?>.value(
          FileResponse(
            path: pfad,
            size: 30,
            bytes: Uint8List(0),
            name: 'name',
            mimeType: 'text/plain',
          ),
        ),
      );

      const group = XTypeGroup(
        extensions: <String>['txt'],
        mimeTypes: <String>['text/plain'],
      );

      const group2 = XTypeGroup(
        extensions: <String>['jpg'],
        mimeTypes: <String>['image/jpg'],
      );

      final XFile? file = await plugin.openFile(
        acceptedTypeGroups: <XTypeGroup>[group, group2],
        initialDirectory: 'some/path/',
      );

      expect(file?.path, pfad);
      expect(file?.mimeType, 'text/plain');
      // File-backed: name, length and content come from the file itself.
      expect(file?.name, 'name.txt');
      expect(await file?.length(), 30);
      expect(await file?.readAsBytes(), Uint8List(30));
    });
  });

  group('openFiles', () {
    test('passes the accepted type groups correctly', () async {
      final String pfad1 = schreibeDatei('name.txt', 30);
      final String pfad2 = schreibeDatei('dir.jpg', 40);
      when(
        mockApi.openFiles(
          'some/path/',
          argThat(
            isA<FileTypes>()
                .having(
                  (FileTypes types) => types.mimeTypes,
                  'mimeTypes',
                  <String>['text/plain', 'image/jpg'],
                )
                .having(
                  (FileTypes types) => types.extensions,
                  'extensions',
                  <String>['txt', 'jpg'],
                ),
          ),
        ),
      ).thenAnswer(
        (_) => Future<List<FileResponse>>.value(<FileResponse>[
          FileResponse(
            path: pfad1,
            size: 30,
            bytes: Uint8List(0),
            name: 'name',
            mimeType: 'text/plain',
          ),
          FileResponse(
            path: pfad2,
            size: 40,
            bytes: Uint8List(0),
            mimeType: 'image/jpg',
          ),
        ]),
      );

      const group = XTypeGroup(
        extensions: <String>['txt'],
        mimeTypes: <String>['text/plain'],
      );

      const group2 = XTypeGroup(
        extensions: <String>['jpg'],
        mimeTypes: <String>['image/jpg'],
      );

      final List<XFile> files = await plugin.openFiles(
        acceptedTypeGroups: <XTypeGroup>[group, group2],
        initialDirectory: 'some/path/',
      );

      expect(files[0].path, pfad1);
      expect(files[0].mimeType, 'text/plain');
      expect(await files[0].length(), 30);
      expect(await files[0].readAsBytes(), Uint8List(30));

      expect(files[1].path, pfad2);
      expect(files[1].mimeType, 'image/jpg');
      expect(await files[1].length(), 40);
      expect(await files[1].readAsBytes(), Uint8List(40));
    });
  });

  test('getDirectoryPath', () async {
    when(
      mockApi.getDirectoryPath('some/path'),
    ).thenAnswer((_) => Future<String?>.value('some/path/chosen/'));

    final String? path = await plugin.getDirectoryPath(
      initialDirectory: 'some/path',
    );

    expect(path, 'some/path/chosen/');
  });
}
