// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package dev.flutter.packages.file_selector_android;

import static dev.flutter.packages.file_selector_android.FileUtils.FILE_SELECTOR_EXCEPTION_PLACEHOLDER_PATH;

import android.app.Activity;
import android.content.ClipData;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.util.Log;
import android.webkit.MimeTypeMap;
import androidx.annotation.ChecksSdkIntAtLeast;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.VisibleForTesting;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import kotlin.Result;
import kotlin.Unit;
import kotlin.jvm.functions.Function1;
import org.jetbrains.annotations.NotNull;

public class FileSelectorApiImpl implements FileSelectorApi {
  private static final String TAG = "FileSelectorApiImpl";
  // Request code for selecting a file.
  private static final int OPEN_FILE = 221;
  // Request code for selecting files.
  private static final int OPEN_FILES = 222;
  // Request code for selecting a directory.
  private static final int OPEN_DIR = 223;

  private final @NonNull NativeObjectFactory objectFactory;
  private final @NonNull AndroidSdkChecker sdkChecker;
  @Nullable ActivityPluginBinding activityPluginBinding;

  private abstract static class OnResultListener {
    public abstract void onResult(int resultCode, @Nullable Intent data);
  }

  // Handles instantiating class objects that are needed by this class. This is provided to be
  // overridden for tests.
  @VisibleForTesting
  static class NativeObjectFactory {
    @NonNull
    Intent newIntent(@NonNull String action) {
      return new Intent(action);
    }

    // THESTIA-PATCH 5 (18.12.2026): Testbare Nahtstellen fuer den
    // Ergebnis-Weg von openFile. Der Weg arbeitet im Hintergrund
    // (THESTIA-PATCH 1) und meldet das Ergebnis auf dem Haupt-Thread
    // zurueck (THESTIA-PATCH 2). Im reinen JUnit-Test laeuft KEIN
    // Android-Haupt-Loop: "new Handler(Looper.getMainLooper()).post()"
    // ist dort ein Stub ohne Wirkung, der Ergebnis-Callback wurde nie
    // ausgeloest und die openFile-Tests schlugen grundsaetzlich fehl
    // ("assertTrue(callbackCalled[0])" ohne jemals gesetzten Wert).
    // Die Fabrik liefert deshalb beides - im Test synchron, in der App
    // unveraendert im Hintergrund und auf dem Haupt-Thread.
    @NonNull
    Executor newExecutor() {
      return Executors.newSingleThreadExecutor();
    }

    void postToMain(@NonNull Runnable runnable) {
      new android.os.Handler(android.os.Looper.getMainLooper()).post(runnable);
    }
  }

  // Interface for an injectable SDK version checker.
  @VisibleForTesting
  interface AndroidSdkChecker {
    @ChecksSdkIntAtLeast(parameter = 0)
    boolean sdkIsAtLeast(int version);
  }

  public FileSelectorApiImpl(@NonNull ActivityPluginBinding activityPluginBinding) {
    this(
        activityPluginBinding,
        new NativeObjectFactory(),
        (int version) -> Build.VERSION.SDK_INT >= version);
  }

  @VisibleForTesting
  FileSelectorApiImpl(
      @NonNull ActivityPluginBinding activityPluginBinding,
      @NonNull NativeObjectFactory objectFactory,
      @NonNull AndroidSdkChecker sdkChecker) {
    this.activityPluginBinding = activityPluginBinding;
    this.objectFactory = objectFactory;
    this.sdkChecker = sdkChecker;
  }

  @Override
  public void openFile(
      @Nullable String initialDirectory,
      @NonNull FileTypes allowedTypes,
      @NonNull Function1<? super Result<FileResponse>, Unit> callback) {
    final Intent intent = objectFactory.newIntent(Intent.ACTION_OPEN_DOCUMENT);
    intent.addCategory(Intent.CATEGORY_OPENABLE);

    setMimeTypes(intent, allowedTypes);
    trySetInitialDirectory(intent, initialDirectory);

    try {
      startActivityForResult(
          intent,
          OPEN_FILE,
          new OnResultListener() {
            @Override
            public void onResult(int resultCode, @Nullable Intent data) {
              if (resultCode == Activity.RESULT_OK && data != null) {
                final Uri uri = data.getData();
                if (uri == null) {
                  // No data retrieved from opening file.
                  ResultUtilsKt.<FileResponse>completeWithError(
                      callback, new Exception("Failed to retrieve data from opening file."));
                  return;
                }

                // THESTIA-PATCH (18.12.2026): toFileResponse kopiert die
                // gewaehlte Datei in den App-Cache - bei grossen Dateien
                // (mehrere GB, z. B. KI-Modelle) dauert das Minuten.
                // Lief das auf dem Haupt-Thread, fror die App ein und
                // Android killte sie (ANR) - "die App beendet sich beim
                // Modell-Import". Deshalb: Kopie im Hintergrund, Ergebnis
                // zurueck auf dem Haupt-Thread (Kanal-Aufrufe gehoeren
                // dorthin).
                // THESTIA-PATCH 5: Hintergrund-Thread und Rueckweg ueber
                // die Fabrik - im Test laeuft beides synchron, in der App
                // bleibt es wie beschrieben (Hintergrund + Haupt-Thread).
                final Executor diener = objectFactory.newExecutor();
                diener.execute(() -> {
                  // THESTIA-PATCH 2 (18.12.2026): Eine Ausnahme im
                  // Hintergrund-Thread beendet auf Android den GANZEN
                  // Prozess (unbehandelte Ausnahme = App-Kill - "die App
                  // schliesst sich beim Modell-Import"). Deshalb wird hier
                  // abgefangen und als Fehler zurueckgemeldet; die Ursache
                  // (z. B. Speicher voll) steht im Text fuer die Diagnose.
                  FileResponse datei = null;
                  String grund = null;
                  try {
                    datei = toFileResponse(uri);
                  } catch (Throwable ausnahme) {
                    grund = String.valueOf(ausnahme);
                  }
                  final FileResponse ergebnis = datei;
                  final String fehlergrund = grund;
                  objectFactory.postToMain(() -> {
                    if (ergebnis != null) {
                      ResultUtilsKt.<FileResponse>completeWithValue(callback, ergebnis);
                    } else {
                      ResultUtilsKt.completeWithError(
                          callback,
                          new Exception(
                              "Failed to read file: " + uri
                                  + (fehlergrund != null ? " (" + fehlergrund + ")" : "")));
                    }
                  });
                });
              } else {
                ResultUtilsKt.completeWithValue(callback, null);
              }
            }
          });
    } catch (Exception exception) {
      ResultUtilsKt.completeWithError(callback, exception);
    }
  }

  @Override
  public void openFiles(
      @Nullable String initialDirectory,
      @NonNull FileTypes allowedTypes,
      @NonNull
          Function1<
                  ? super @NotNull Result<? extends @NotNull List<@NotNull FileResponse>>,
                  @NotNull Unit>
              callback) {
    final Intent intent = objectFactory.newIntent(Intent.ACTION_OPEN_DOCUMENT);
    intent.addCategory(Intent.CATEGORY_OPENABLE);
    intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);

    setMimeTypes(intent, allowedTypes);
    trySetInitialDirectory(intent, initialDirectory);

    try {
      startActivityForResult(
          intent,
          OPEN_FILES,
          new OnResultListener() {
            @Override
            public void onResult(int resultCode, @Nullable Intent data) {
              if (resultCode == Activity.RESULT_OK && data != null) {
                // Only one file was returned.
                final Uri uri = data.getData();
                if (uri != null) {
                  final FileResponse file = toFileResponse(uri);
                  if (file != null) {
                    ResultUtilsKt.completeWithValue(callback, Collections.singletonList(file));
                  } else {
                    ResultUtilsKt.completeWithError(
                        callback, new Exception("Failed to read file: " + uri));
                  }
                }

                // Multiple files were returned.
                final ClipData clipData = data.getClipData();
                if (clipData != null) {
                  final List<FileResponse> files = new ArrayList<>(clipData.getItemCount());
                  for (int i = 0; i < clipData.getItemCount(); i++) {
                    final ClipData.Item clipItem = clipData.getItemAt(i);
                    final FileResponse file = toFileResponse(clipItem.getUri());
                    if (file != null) {
                      files.add(file);
                    } else {
                      ResultUtilsKt.completeWithError(
                          callback, new Exception("Failed to read file: " + uri));
                      return;
                    }
                  }
                  ResultUtilsKt.completeWithValue(callback, files);
                }
              } else {
                ResultUtilsKt.completeWithValue(callback, new ArrayList<>());
              }
            }
          });
    } catch (Exception exception) {
      ResultUtilsKt.completeWithError(callback, exception);
    }
  }

  @Override
  public void getDirectoryPath(
      @Nullable String initialDirectory,
      @NonNull Function1<? super @NotNull Result<String>, @NotNull Unit> callback) {
    final Intent intent = objectFactory.newIntent(Intent.ACTION_OPEN_DOCUMENT_TREE);
    trySetInitialDirectory(intent, initialDirectory);

    try {
      startActivityForResult(
          intent,
          OPEN_DIR,
          new OnResultListener() {
            @Override
            public void onResult(int resultCode, @Nullable Intent data) {
              if (resultCode == Activity.RESULT_OK && data != null) {
                final Uri uri = data.getData();
                if (uri == null) {
                  // No data retrieved from opening directory.
                  ResultUtilsKt.completeWithError(
                      callback, new Exception("Failed to retrieve data from opening directory."));
                  return;
                }

                final Uri docUri =
                    DocumentsContract.buildDocumentUriUsingTree(
                        uri, DocumentsContract.getTreeDocumentId(uri));
                try {
                  final String path =
                      FileUtils.getPathFromUri(activityPluginBinding.getActivity(), docUri);
                  ResultUtilsKt.completeWithValue(callback, path);
                } catch (UnsupportedOperationException exception) {
                  ResultUtilsKt.completeWithError(callback, exception);
                }
              } else {
                ResultUtilsKt.<String>completeWithValue(callback, null);
              }
            }
          });
    } catch (Exception exception) {
      ResultUtilsKt.completeWithError(callback, exception);
    }
  }

  public void setActivityPluginBinding(@Nullable ActivityPluginBinding activityPluginBinding) {
    this.activityPluginBinding = activityPluginBinding;
  }

  // Setting the mimeType with `setType` is required when opening files. This handles setting the
  // mimeType based on the `mimeTypes` list and converts extensions to mimeTypes.
  // See https://developer.android.com/guide/components/intents-common#OpenFile
  private void setMimeTypes(@NonNull Intent intent, @NonNull FileTypes allowedTypes) {
    final Set<String> allMimetypes = new HashSet<>();
    allMimetypes.addAll(allowedTypes.getMimeTypes());
    allMimetypes.addAll(tryConvertExtensionsToMimetypes(allowedTypes.getExtensions()));

    if (allMimetypes.isEmpty()) {
      intent.setType("*/*");
    } else if (allMimetypes.size() == 1) {
      intent.setType(allMimetypes.iterator().next());
    } else {
      intent.setType("*/*");
      intent.putExtra(Intent.EXTRA_MIME_TYPES, allMimetypes.toArray(new String[0]));
    }
  }

  // Attempts to convert each extension to Android compatible mimeType. Logs a warning if an
  // extension could not be converted.
  @NonNull
  private List<String> tryConvertExtensionsToMimetypes(@NonNull List<String> extensions) {
    if (extensions.isEmpty()) {
      return Collections.emptyList();
    }

    final MimeTypeMap mimeTypeMap = MimeTypeMap.getSingleton();
    final Set<String> mimeTypes = new HashSet<>();
    for (String extension : extensions) {
      final String mimetype = mimeTypeMap.getMimeTypeFromExtension(extension);
      if (mimetype != null) {
        mimeTypes.add(mimetype);
      } else {
        Log.w(TAG, "Extension not supported: " + extension);
      }
    }

    return new ArrayList<>(mimeTypes);
  }

  private void trySetInitialDirectory(@NonNull Intent intent, @Nullable String initialDirectory) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && initialDirectory != null) {
      intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(initialDirectory));
    }
  }

  private void startActivityForResult(
      @NonNull Intent intent, int attemptRequestCode, @NonNull OnResultListener resultListener)
      throws Exception {
    if (activityPluginBinding == null) {
      throw new Exception("No activity is available.");
    }
    activityPluginBinding.addActivityResultListener(
        new PluginRegistry.ActivityResultListener() {
          @Override
          public boolean onActivityResult(int requestCode, int resultCode, @Nullable Intent data) {
            if (requestCode == attemptRequestCode) {
              resultListener.onResult(resultCode, data);
              activityPluginBinding.removeActivityResultListener(this);
              return true;
            }

            return false;
          }
        });
    activityPluginBinding.getActivity().startActivityForResult(intent, attemptRequestCode);
  }

  @Nullable
  FileResponse toFileResponse(@NonNull Uri uri) {
    if (activityPluginBinding == null) {
      Log.d(TAG, "Activity is not available.");
      return null;
    }

    final ContentResolver contentResolver =
        activityPluginBinding.getActivity().getContentResolver();

    String name = null;
    Long size = null;
    try (Cursor cursor = contentResolver.query(uri, null, null, null, null, null)) {
      if (cursor != null && cursor.moveToFirst()) {
        // Note it's called "Display Name". This is
        // provider-specific, and might not necessarily be the file name.
        final int nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
        if (nameIndex >= 0) {
          name = cursor.getString(nameIndex);
        }

        final int sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE);
        // If the size is unknown, the value stored is null. This will
        // happen often: The storage API allows for remote files, whose
        // size might not be locally known.
        if (!cursor.isNull(sizeIndex)) {
          // THESTIA-PATCH 4 (18.12.2026): getLong statt getInt. Ein
          // int laeuft oberhalb von 2^31 Bytes (2 GB) ueber - und genau
          // so grosse GGUF-Modelle gibt es. Das Feld size der
          // Pigeon-Schnittstelle ist ohnehin ein Long.
          size = cursor.getLong(sizeIndex);
        }
      }
    }

    if (size == null) {
      return null;
    }

    // THESTIA-PATCH 3 (18.12.2026): Keine Ganz-Datei-Allokation mehr.
    // Upstream las hier die KOMPLETTE Datei in einen byte-Puffer
    // ("final byte[] bytes = new byte[size]" + DataInputStream.readFully),
    // um sie in FileResponse.bytes an Dart zu uebergeben. Bei einem
    // 1,1-GB-GGUF verlangte "new byte[size]" auf einen Schlag
    // 1099627824 Bytes - Android killte die App mit OutOfMemoryError
    // (Growth Limit 256 MB). NOETIG war das nie: die Datei liegt zu
    // diesem Zeitpunkt bereits als gestreamte Kopie im App-Cache (siehe
    // unten) und die App arbeitet ohnehin mit deren Pfad. bytes bleibt
    // deshalb leer - der Datei-Inhalt wird nie in den Speicher geladen,
    // nur mit einem kleinen Puffer durchgereicht (FileUtils.copy).

    String uriPath;
    FileSelectorNativeException nativeError = null;

    try {
      uriPath = FileUtils.getPathFromCopyOfFileFromUri(activityPluginBinding.getActivity(), uri);
    } catch (IOException e) {
      // If closing the output stream fails, we cannot be sure that the
      // target file was written in full. Flushing the stream merely moves
      // the bytes into the OS, not necessarily to the file.
      uriPath = null;
    } catch (SecurityException e) {
      // Calling `ContentResolver#openInputStream()` has been reported to throw a
      // `SecurityException` on some devices in certain circumstances. Instead of crashing, we
      // return `null`.
      //
      // See https://github.com/flutter/flutter/issues/100025 for more details.
      uriPath = null;
    } catch (IllegalArgumentException e) {
      uriPath = FILE_SELECTOR_EXCEPTION_PLACEHOLDER_PATH;
      nativeError =
          new FileSelectorNativeException(
              FileSelectorExceptionCode.ILLEGAL_ARGUMENT_EXCEPTION,
              e.getMessage() == null ? "" : e.getMessage());
    }

    if (uriPath == null) {
      // `getPathFromCopyOfFileFromUri` can fail to produce a path: either by
      // throwing (handled above by returning a null `uriPath`) or by returning
      // null directly. Return null so the caller surfaces the failure to Dart,
      // instead of building a `FileResponse` with a null `path`, which the
      // non-null field rejects at runtime.
      // See https://github.com/flutter/flutter/issues/159568.
      return null;
    }

    // bytes bleibt leer (THESTIA-PATCH 3) - die gestreamte Kopie im
    // App-Cache ist die Datenquelle, nicht ein Speicher-Puffer.
    return new FileResponse(
        uriPath, contentResolver.getType(uri), name, size, new byte[0], nativeError);
  }
}
