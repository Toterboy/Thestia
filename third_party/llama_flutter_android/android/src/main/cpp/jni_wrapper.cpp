#include <jni.h>
#include <string>
#include <vector>
#include <atomic>
#include <ctime>
#include <cstring>
#include <android/log.h>
#include "llama.h"
#include <vulkan/vulkan.h>


#define LOG_TAG "LlamaJNI"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

static llama_model* g_model = nullptr;
static llama_context* g_ctx = nullptr;
static const llama_vocab* g_vocab = nullptr;
static llama_sampler* g_sampler = nullptr;
static std::atomic<bool> g_stop_flag{false};
static int g_n_past = 0;  // Track the number of tokens already in KV cache

// DER FEHLERGRUND (19.12.2026, NUTZERBEFUND "Das KI Modell laesst
// sich jetzt zwar importieren aber nicht laden"): llama.cpp meldet
// den echten Grund eines gescheiterten Ladens nur ueber seinen
// Logger - z. B. "unknown model architecture: 'lfm3'", wenn die
// eingebaute llama.cpp-Version das Modell noch nicht kennt. Ohne
// diesen Puffer stand in der Ausnahme nur "Failed to load model",
// und die Ursache war allein im logcat zu sehen. M4: nie still
// verschlucken - die letzte Log-Zeile gehoert in die Meldung.
static std::string g_log_puffer;
static bool g_log_fangen = false;

static void logiere(enum ggml_log_level stufe, const char* text,
                    void* /*user_data*/) {
    __android_log_print(stufe >= GGML_LOG_LEVEL_ERROR ? ANDROID_LOG_ERROR
                                                      : ANDROID_LOG_INFO,
                        LOG_TAG, "%s", text);
    // DER PUFFER DARF NIE WERFEN (19.12.2026): dieser Aufruf lebt mitten
    // im Stack von llama.cpp - eine Ausnahme hier (std::bad_alloc beim
    // Vergrößern) würde quer durch die Bibliothek laufen und an der
    // JNI-Grenze den Prozess töten (std::terminate). Deshalb: fangen,
    // protokollieren, weitermachen.
    try {
        if (g_log_fangen && g_log_puffer.size() < 8192) {
            g_log_puffer += text;
        }
    } catch (const std::exception& fehler) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "Log-Puffer voll: %s", fehler.what());
    } catch (...) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "Log-Puffer: unbekannte Ausnahme");
    }
}

// Die letzte inhaltliche Zeile des Logs - das ist die eigentliche
// Fehlermeldung (leere Zeilen zählen nicht, und die Fortschritts-Punkte
// des Ladens ("...........") sind keine Meldung).
static std::string letzteLogZeile(const std::string& puffer) {
    std::string letzte;
    size_t start = 0;
    while (start < puffer.size()) {
        size_t ende = puffer.find('\n', start);
        std::string zeile = puffer.substr(
            start,
            (ende == std::string::npos) ? std::string::npos : ende - start);
        while (!zeile.empty() &&
               (zeile.back() == '\r' || zeile.back() == ' ')) {
            zeile.pop_back();
        }
        // NUR PUNKTE (der Fortschritt des Ladens) sind keine Zeile -
        // sonst stünde in der Meldung "..." statt des echten Grundes.
        const bool nurPunkte =
            !zeile.empty() &&
            zeile.find_first_not_of('.') == std::string::npos;
        if (!zeile.empty() && !nurPunkte) {
            letzte = zeile;
        }
        if (ende == std::string::npos) break;
        start = ende + 1;
    }
    // Begrenzen: die Meldung geht in einen Dialog, nicht in einen Log.
    // UTF-8-SICHER: mitten in einem Mehrbyte-Zeichen darf nicht
    // abgeschnitten werden - das ergäbe kaputte Zeichen im Dialog.
    if (letzte.size() > 400) {
        size_t grenze = 400;
        while (grenze > 0 &&
               (static_cast<unsigned char>(letzte[grenze]) & 0xC0) == 0x80) {
            grenze--;
        }
        letzte = letzte.substr(0, grenze);
    }
    return letzte;
}

// Schaltet das Fangen der Log-Zeilen fuer die Dauer des Ladens ein.
struct LogFang {
    LogFang() {
        g_log_puffer.clear();
        g_log_fangen = true;
        llama_log_set(logiere, nullptr);
    }
    ~LogFang() { g_log_fangen = false; }
    std::string grund() const { return letzteLogZeile(g_log_puffer); }
};

// Helper function to validate UTF-8 strings
static bool isValidUTF8(const char* str, size_t len) {
    if (!str) return false;
    
    const unsigned char* bytes = reinterpret_cast<const unsigned char*>(str);
    size_t i = 0;
    
    while (i < len) {
        unsigned char c = bytes[i];
        
        // ASCII character (0xxxxxxx)
        if ((c & 0x80) == 0) {
            i++;
            continue;
        }
        
        // Multi-byte sequence start (110xxxxx, 1110xxxx, or 11110xxx)
        int num_bytes = 0;
        if ((c & 0xE0) == 0xC0) {
            num_bytes = 2; // 110xxxxx
        } else if ((c & 0xF0) == 0xE0) {
            num_bytes = 3; // 1110xxxx
        } else if ((c & 0xF8) == 0xF0) {
            num_bytes = 4; // 11110xxx
        } else {
            // Invalid first byte
            return false;
        }
        
        // Check if we have enough bytes left
        if (i + num_bytes > len) {
            return false;
        }
        
        // Check continuation bytes (10xxxxxx)
        for (int j = 1; j < num_bytes; j++) {
            if ((bytes[i + j] & 0xC0) != 0x80) {
                return false;
            }
        }
        
        // Check for overlong encodings and invalid code points
        if (num_bytes == 2) {
            // Overlong encoding of ASCII character
            if ((c & 0x1E) == 0) return false;
        } else if (num_bytes == 3) {
            // Invalid surrogate halves (U+D800-U+DFFF)
            if (c == 0xED && (bytes[i + 1] & 0x20) == 0x20) return false;
            // Overlong encoding
            if (c == 0xE0 && (bytes[i + 1] & 0x20) == 0) return false;
        } else if (num_bytes == 4) {
            // Out of Unicode range (> U+10FFFF)
            if (c > 0xF4) return false;
            // Overlong encoding
            if (c == 0xF0 && (bytes[i + 1] & 0x30) == 0) return false;
            // Invalid code points (> U+10FFFF)
            if (c == 0xF4 && bytes[i + 1] > 0x8F) return false;
        }
        
        i += num_bytes;
    }
    
    return true;
}

// Helper function to sanitize UTF-8 strings
static std::string sanitizeUTF8(const char* str, size_t len) {
    if (!str || len == 0) return "";
    
    // First try to validate as-is
    if (isValidUTF8(str, len)) {
        return std::string(str, len);
    }
    
    // If invalid, create a sanitized version
    std::string result;
    result.reserve(len);
    
    const unsigned char* bytes = reinterpret_cast<const unsigned char*>(str);
    size_t i = 0;
    
    while (i < len) {
        unsigned char c = bytes[i];
        
        // ASCII character (0xxxxxxx)
        if ((c & 0x80) == 0) {
            result += c;
            i++;
            continue;
        }
        
        // Multi-byte sequence start
        int num_bytes = 0;
        if ((c & 0xE0) == 0xC0) {
            num_bytes = 2;
        } else if ((c & 0xF0) == 0xE0) {
            num_bytes = 3;
        } else if ((c & 0xF8) == 0xF0) {
            num_bytes = 4;
        } else {
            // Invalid first byte, replace with replacement character
            result += "\xEF\xBF\xBD"; // 
            i++;
            continue;
        }
        
        // Check if we have enough bytes left
        if (i + num_bytes > len) {
            result += "\xEF\xBF\xBD"; // 
            break;
        }
        
        // Extract the sequence
        std::string seq(reinterpret_cast<const char*>(bytes + i), num_bytes);
        
        // Validate the sequence
        if (isValidUTF8(seq.c_str(), num_bytes)) {
            result += seq;
        } else {
            // Invalid sequence, replace with replacement character
            result += "\xEF\xBF\xBD"; // 
        }
        
        i += num_bytes;
    }
    
    return result;
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeDetectGpu(
        JNIEnv* env, jobject /* this */, jlongArray outStats) {

    // Zero out output array as safe default (-1 = unknown)
    jlong defaults[2] = {-1L, -1L};
    env->SetLongArrayRegion(outStats, 0, 2, defaults);

    // Minimal instance â€” no extensions, no validation layers (crash risk on some devices)
    VkApplicationInfo appInfo{};
    appInfo.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    appInfo.apiVersion = VK_API_VERSION_1_0;

    VkInstanceCreateInfo createInfo{};
    createInfo.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    createInfo.pApplicationInfo = &appInfo;
    createInfo.enabledExtensionCount = 0;
    createInfo.ppEnabledExtensionNames = nullptr;
    createInfo.enabledLayerCount = 0;
    createInfo.ppEnabledLayerNames = nullptr;

    VkInstance instance = VK_NULL_HANDLE;
    if (vkCreateInstance(&createInfo, nullptr, &instance) != VK_SUCCESS) {
        LOGI("nativeDetectGpu: vkCreateInstance failed â€” no Vulkan");
        return nullptr;
    }

    // Enumerate physical devices
    uint32_t deviceCount = 0;
    vkEnumeratePhysicalDevices(instance, &deviceCount, nullptr);
    if (deviceCount == 0) {
        LOGI("nativeDetectGpu: no physical devices found");
        vkDestroyInstance(instance, nullptr);
        return nullptr;
    }

    std::vector<VkPhysicalDevice> devices(deviceCount);
    vkEnumeratePhysicalDevices(instance, &deviceCount, devices.data());

    // Select device with the largest device-local memory heap
    VkPhysicalDevice bestDevice = VK_NULL_HANDLE;
    VkDeviceSize bestHeapSize = 0;

    for (auto& dev : devices) {
        VkPhysicalDeviceMemoryProperties memProps{};
        vkGetPhysicalDeviceMemoryProperties(dev, &memProps);
        for (uint32_t i = 0; i < memProps.memoryHeapCount; i++) {
            if ((memProps.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) &&
                memProps.memoryHeaps[i].size > bestHeapSize) {
                bestHeapSize = memProps.memoryHeaps[i].size;
                bestDevice = dev;
            }
        }
    }

    if (bestDevice == VK_NULL_HANDLE) {
        LOGI("nativeDetectGpu: no device-local memory found");
        vkDestroyInstance(instance, nullptr);
        return nullptr;
    }

    // Check for compute queue support
    uint32_t queueFamilyCount = 0;
    vkGetPhysicalDeviceQueueFamilyProperties(bestDevice, &queueFamilyCount, nullptr);
    std::vector<VkQueueFamilyProperties> queueFamilies(queueFamilyCount);
    vkGetPhysicalDeviceQueueFamilyProperties(bestDevice, &queueFamilyCount, queueFamilies.data());

    bool hasComputeQueue = false;
    for (auto& qf : queueFamilies) {
        if (qf.queueFlags & VK_QUEUE_COMPUTE_BIT) {
            hasComputeQueue = true;
            break;
        }
    }

    if (!hasComputeQueue) {
        LOGI("nativeDetectGpu: no compute queue â€” GPU not usable for inference");
        vkDestroyInstance(instance, nullptr);
        return nullptr;
    }

    // Read device properties
    VkPhysicalDeviceProperties props{};
    vkGetPhysicalDeviceProperties(bestDevice, &props);

    // Populate outStats
    jlong stats[2];
    stats[0] = static_cast<jlong>(props.apiVersion);
    stats[1] = static_cast<jlong>(bestHeapSize);
    env->SetLongArrayRegion(outStats, 0, 2, stats);

    LOGI("nativeDetectGpu: GPU='%s' apiVersion=%u heapSize=%llu hasCompute=%d",
         props.deviceName,
         props.apiVersion,
         (unsigned long long)bestHeapSize,
         hasComputeQueue ? 1 : 0);

    vkDestroyInstance(instance, nullptr);
    return env->NewStringUTF(props.deviceName);
}

// ---------------------------------------------------------------------------
// DIE JNI-GRENZE HÄRTEN (20.12.2026, GERÄTE-LOG Nothing Phone (2)).
//
// DER BEFUND (tombstone des Handys): "Fatal signal 6 (SIGABRT) ... Abort
// message: 'No pending exception expected: java.lang.NoSuchMethodError: no
// non-static method "Lc12;.invoke(Ljava/lang/Object;)Ljava/lang/Object;"'".
// Die Verkleinerung (R8) des Release-Builds hatte die Lambda-Klasse des
// Fortschritts-Rückrufs umbenannt und dabei "invoke" verschüttet -
// GetMethodID ließ NoSuchMethodError ANHÄNGEN, und der DANACH folgende
// FindClass-Aufruf räumte ART uns ab (Prozess tot, ohne Meldung). Genau
// das war der stille Absturz beim Laden - BEIDE Modelle, nur im Release.
//
// ZWEI LEHREN, beide hier umgesetzt:
//   1. Nach JEDEM JNI-Aufruf, der eine Java-Ausnahme auslösen kann, wird
//      geprüft und aufgeräumt (javaAusnahmeWegraeumen).
//   2. Rückrufe laufen über das INTERFACE (kotlin/jvm/functions/Function1),
//      nicht über die konkret übergebene Klasse - deren Namen darf der
//      Verkleinerer ändern.
// ---------------------------------------------------------------------------

/// Räumt eine anhängende Java-Ausnahme weg und liefert ihre Meldung.
///
/// DER WEG: ExceptionCheck vor jedem weiteren JNI-Aufruf. Die Meldung
/// (Throwable.toString()) kommt mit, weil sie der sichtbare "Grund"
/// wird (M4: nie still verschlucken).
static std::string javaAusnahmeWegraeumen(JNIEnv* env) {
    if (!env->ExceptionCheck()) return std::string();
    jthrowable ausnahme = env->ExceptionOccurred();
    env->ExceptionClear();
    std::string text = "Java-Ausnahme";
    if (ausnahme != nullptr) {
        jclass klasse = env->GetObjectClass(ausnahme);
        if (klasse != nullptr) {
            jmethodID toString =
                env->GetMethodID(klasse, "toString", "()Ljava/lang/String;");
            if (toString != nullptr && !env->ExceptionCheck()) {
                jstring jtext =
                    (jstring)env->CallObjectMethod(ausnahme, toString);
                if (!env->ExceptionCheck() && jtext != nullptr) {
                    const char* zeichen = env->GetStringUTFChars(jtext, nullptr);
                    if (zeichen != nullptr) {
                        text = zeichen;
                        env->ReleaseStringUTFChars(jtext, zeichen);
                    }
                    env->DeleteLocalRef(jtext);
                }
            }
            env->DeleteLocalRef(klasse);
        }
        env->DeleteLocalRef(ausnahme);
    }
    // Der Aufräum-Weg darf selbst keine Ausnahme zurücklassen.
    if (env->ExceptionCheck()) env->ExceptionClear();
    return text;
}

/// Wirft eine sichtbare Java-Ausnahme - auch wenn schon eine anhängt.
///
/// DER WEG (20.12.2026): Erst aufräumen, dann werfen. Mit einer
/// anhängenden Ausnahme wäre FindClass der nächste Todesstoß (siehe
/// oben) - und ein Fehler ohne Meldung ist besser als gar keiner.
static void wirfJavaFehler(JNIEnv* env, const char* klasse,
                           const std::string& meldung) {
    std::string alt = javaAusnahmeWegraeumen(env);
    if (!alt.empty()) {
        LOGE("Java-Ausnahme vor dem Werfen ersetzt: %s", alt.c_str());
    }
    jclass ziel = env->FindClass(klasse);
    if (ziel == nullptr) {
        env->ExceptionClear();
        LOGE("Fehlerklasse %s nicht gefunden - Meldung: %s", klasse,
             meldung.c_str());
        return;
    }
    env->ThrowNew(ziel, meldung.c_str());
    env->DeleteLocalRef(ziel);
}

/// Ruft einen Kotlin-Rückruf `(...) -> Unit` sicher auf.
///
/// DER WEG (20.12.2026): Ein Kotlin-Funktionstyp ist
/// `kotlin.jvm.functions.Function1` mit der Methode
/// `invoke(Ljava/lang/Object;)Ljava/lang/Object;`. Gesucht wird sie am
/// INTERFACE und nicht an der übergebenen Klasse - deren Name ist die
/// Sache des Verkleinerers (R8), und genau daran starb die App. Nur
/// wenn auch das Interface nichts hergibt, wird am konkreten Objekt
/// nachgesehen (der alte Weg). Und wenn beides fehlschlägt: eine
/// sichtbare Meldung statt eines Absturzes.
///
/// Liefert false und setzt [grund], wenn der Rückruf nicht erreichbar
/// oder selbst gescheitert ist.
static bool rufeRueckrufAuf(JNIEnv* env, jobject rueckruf, jobject argument,
                            std::string& grund) {
    if (rueckruf == nullptr) return true;
    // ZUERST die Schnittstelle suchen.
    jmethodID invokeMethod = nullptr;
    jclass schnittstelle = env->FindClass("kotlin/jvm/functions/Function1");
    if (schnittstelle != nullptr && !env->ExceptionCheck()) {
        invokeMethod = env->GetMethodID(
            schnittstelle, "invoke", "(Ljava/lang/Object;)Ljava/lang/Object;");
        if (invokeMethod == nullptr) env->ExceptionClear();
        env->DeleteLocalRef(schnittstelle);
    } else {
        env->ExceptionClear();
    }
    // NOTWEG: die konkrete Klasse des Rückrufs (so wie vor dem Fix).
    if (invokeMethod == nullptr) {
        jclass klasse = env->GetObjectClass(rueckruf);
        if (klasse != nullptr && !env->ExceptionCheck()) {
            invokeMethod = env->GetMethodID(
                klasse, "invoke", "(Ljava/lang/Object;)Ljava/lang/Object;");
            if (invokeMethod == nullptr) env->ExceptionClear();
            env->DeleteLocalRef(klasse);
        } else {
            env->ExceptionClear();
        }
    }
    if (invokeMethod == nullptr) {
        grund =
            "Der Lade-/Token-Rückruf ist nicht erreichbar (Methode "
            "\"invoke\" nicht gefunden - vermutlich von der Verkleinerung "
            "der App umbenannt). Bitte einen NEUEN Build installieren.";
        return false;
    }
    jobject ergebnis = env->CallObjectMethod(rueckruf, invokeMethod, argument);
    std::string ausnahme = javaAusnahmeWegraeumen(env);
    if (ergebnis != nullptr) env->DeleteLocalRef(ergebnis);
    if (!ausnahme.empty()) {
        grund = "Der Rückruf ist gescheitert: " + ausnahme;
        return false;
    }
    return true;
}

// DER EIGENTLICHE LADEWEG - ohne JNI-Schutzschicht.
static void ladeModellImpl(JNIEnv* env, jstring path, jlong n_threads,
    jlong ctx_size, jlong n_gpu_layers, jobject progress_callback);

extern "C" JNIEXPORT void JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeLoadModel(
    JNIEnv* env, jobject thiz,
    jstring path, jlong n_threads, jlong ctx_size, jlong n_gpu_layers,
    jobject progress_callback) {
    // DER SCHUTZ (19.12.2026, NUTZERBEFUND "Wenn ich das KI Modell lade
    // schließt sich die App"): eine C++-Ausnahme, die durch die JNI-
    // Grenze entkommt, ruft std::terminate auf - der Prozess stirbt OHNE
    // Meldung, die App verschwindet. Deshalb landet hier JEDER Fehler in
    // einer Java-Ausnahme (die Kotlin-Seite meldet sie sichtbar, M4).
    try {
        ladeModellImpl(env, path, n_threads, ctx_size, n_gpu_layers,
                       progress_callback);
    } catch (const std::exception& fehler) {
        LOGE("nativeLoadModel: C++-Ausnahme: %s", fehler.what());
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       std::string("Failed to load model: ") + fehler.what());
    } catch (...) {
        LOGE("nativeLoadModel: unbekannte C++-Ausnahme");
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       "Failed to load model: unknown native error");
    }
}

static void ladeModellImpl(JNIEnv* env, jstring path, jlong n_threads,
    jlong ctx_size, jlong n_gpu_layers, jobject progress_callback) {
    
    const char* model_path = env->GetStringUTFChars(path, nullptr);
    if (model_path == nullptr) {
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       "Failed to load model: no memory for the path");
        return;
    }
    LOGI("Loading model: %s", model_path);

    // Model parameters
    llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = n_gpu_layers;
    // SPEICHERWEG (19.12.2026 geprüft): load_mode bleibt LLAMA_LOAD_MODE_
    // AUTO - das bedeutet in b13501 mmap, solange das Gerät es kann
    // (llama-model-loader.cpp: use_mmap = ... || LOAD_MODE_AUTO). Die
    // 1,1 GB liegen also als Datei-Abbildung im Speicher und werden
    // nicht als Ganzes kopiert - kein mlock (das würde Androids
    // Low-Memory-Killer reizen).
    
    // Load model - der Log-Puffer faengt den echten Grund eines
    // gescheiterten Ladens mit (siehe LogFang).
    LogFang fang;
    g_model = llama_model_load_from_file(model_path, model_params);
    env->ReleaseStringUTFChars(path, model_path);
    
    if (!g_model) {
        LOGE("Failed to load model");
        std::string grund = fang.grund();
        std::string meldung = grund.empty()
            ? std::string("Failed to load model")
            : std::string("Failed to load model: ") + grund;
        wirfJavaFehler(env, "java/lang/RuntimeException", meldung);
        return;
    }

    // Context parameters with memory optimizations for low-end devices
    llama_context_params ctx_params = llama_context_default_params();
    ctx_params.n_ctx = ctx_size;
    ctx_params.n_threads = n_threads;
    ctx_params.n_threads_batch = n_threads;
    
    // Memory optimization: reduce memory usage by limiting batch processing
    ctx_params.n_batch = 512;  // Process smaller batches to reduce memory spikes

    // Create context (using new API)
    g_ctx = llama_init_from_model(g_model, ctx_params);
    if (!g_ctx) {
        llama_model_free(g_model);
        g_model = nullptr;
        std::string grund = fang.grund();
        std::string meldung = grund.empty()
            ? std::string("Failed to create context")
            : std::string("Failed to create context: ") + grund;
        wirfJavaFehler(env, "java/lang/RuntimeException", meldung);
        return;
    }

    // Get vocab for tokenization
    g_vocab = llama_model_get_vocab(g_model);
    LOGI("Vocab initialized: %p", (void*)g_vocab);
    
    if (!g_vocab) {
        llama_free(g_ctx);
        llama_model_free(g_model);
        g_ctx = nullptr;
        g_model = nullptr;
        std::string grund = fang.grund();
        std::string meldung = grund.empty()
            ? std::string("Failed to get vocab from model")
            : std::string("Failed to get vocab from model: ") + grund;
        wirfJavaFehler(env, "java/lang/RuntimeException", meldung);
        return;
    }
    
    // Reset KV cache position counter for new model
    g_n_past = 0;

    // Report progress completion
    //
    // DIE ABSTURZSTELLE (20.12.2026, GERÄTE-LOG): genau hier starb die
    // App (NoSuchMethodError an "invoke", dann ART-Abräumung). Jetzt:
    // sicherer Rückruf über die Schnittstelle (rufeRueckrufAuf) und im
    // Fehlerfall eine SICHTBARE Meldung statt des Todes.
    if (progress_callback) {
        jclass doubleClass = env->FindClass("java/lang/Double");
        jmethodID doubleConstructor = nullptr;
        jobject doubleObj = nullptr;
        if (doubleClass != nullptr && !env->ExceptionCheck()) {
            doubleConstructor = env->GetMethodID(doubleClass, "<init>", "(D)V");
            if (doubleConstructor != nullptr && !env->ExceptionCheck()) {
                doubleObj = env->NewObject(doubleClass, doubleConstructor, 1.0);
            }
        }
        if (doubleClass != nullptr) env->DeleteLocalRef(doubleClass);
        std::string rueckrufGrund;
        bool aufgerufen =
            doubleObj != nullptr &&
            rufeRueckrufAuf(env, progress_callback, doubleObj, rueckrufGrund);
        if (doubleObj != nullptr) env->DeleteLocalRef(doubleObj);
        if (!aufgerufen) {
            if (rueckrufGrund.empty()) {
                rueckrufGrund =
                    "java/lang/Double war nicht erreichbar (der "
                    "Fortschritt meldet sonst nie 100 Prozent).";
            }
            javaAusnahmeWegraeumen(env);
            LOGE("Fortschritts-Rückruf gescheitert: %s",
                 rueckrufGrund.c_str());
            // DER WEG: Der Fehler wird sichtbar (M4) - und weil das
            // Modell sonst HALB da stünde (geladen, aber nie als
            // fertig gemeldet), wird hier sauber aufgeräumt.
            llama_free(g_ctx);
            llama_model_free(g_model);
            g_ctx = nullptr;
            g_model = nullptr;
            g_vocab = nullptr;
            wirfJavaFehler(env, "java/lang/RuntimeException",
                           std::string("Failed to load model: ") +
                               rueckrufGrund);
            return;
        }
    }

    LOGI("Model loaded successfully");
}

static jobject g_token_callback = nullptr;

// DER EIGENTLICHE ERZEUGUNGSWEG - ohne JNI-Schutzschicht.
static void erzeugeImpl(JNIEnv* env,
    jstring prompt, jlong max_tokens, 
    jdouble temperature, jdouble top_p, jlong top_k, jdouble min_p, jdouble typical_p,
    jdouble repeat_penalty, jdouble frequency_penalty, jdouble presence_penalty, jlong repeat_last_n,
    jlong mirostat, jdouble mirostat_tau, jdouble mirostat_eta,
    jlong seed, jboolean penalize_newline,
    jobject token_callback);

extern "C" JNIEXPORT void JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeGenerate(
    JNIEnv* env, jobject thiz,
    jstring prompt, jlong max_tokens, 
    jdouble temperature, jdouble top_p, jlong top_k, jdouble min_p, jdouble typical_p,
    jdouble repeat_penalty, jdouble frequency_penalty, jdouble presence_penalty, jlong repeat_last_n,
    jlong mirostat, jdouble mirostat_tau, jdouble mirostat_eta,
    jlong seed, jboolean penalize_newline,
    jobject token_callback) {
    // SCHUTZ WIE BEIM LADEN (19.12.2026): keine C++-Ausnahme darf durch
    // die JNI-Grenze - dort hieße das std::terminate und die App wäre
    // still tot. Jeder Fehler wird zur Java-Ausnahme.
    try {
        erzeugeImpl(env, prompt, max_tokens, temperature, top_p, top_k,
                    min_p, typical_p, repeat_penalty, frequency_penalty,
                    presence_penalty, repeat_last_n, mirostat, mirostat_tau,
                    mirostat_eta, seed, penalize_newline, token_callback);
    } catch (const std::exception& fehler) {
        LOGE("nativeGenerate: C++-Ausnahme: %s", fehler.what());
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       std::string("Generation failed: ") + fehler.what());
    } catch (...) {
        LOGE("nativeGenerate: unbekannte C++-Ausnahme");
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       "Generation failed: unknown native error");
    }
}

static void erzeugeImpl(JNIEnv* env,
    jstring prompt, jlong max_tokens, 
    jdouble temperature, jdouble top_p, jlong top_k, jdouble min_p, jdouble typical_p,
    jdouble repeat_penalty, jdouble frequency_penalty, jdouble presence_penalty, jlong repeat_last_n,
    jlong mirostat, jdouble mirostat_tau, jdouble mirostat_eta,
    jlong seed, jboolean penalize_newline,
    jobject token_callback) {
    
    if (g_token_callback != nullptr) {
        env->DeleteGlobalRef(g_token_callback);
        g_token_callback = nullptr;
    }
    g_token_callback = env->NewGlobalRef(token_callback);
    
    if (!g_model || !g_ctx || !g_vocab) {
        wirfJavaFehler(env, "java/lang/IllegalStateException",
                       "Model not loaded");
        return;
    }

    // Clear memory from previous generation to start fresh
    const char* prompt_str = env->GetStringUTFChars(prompt, nullptr);
    g_stop_flag = false;
    
    const int prompt_len = strlen(prompt_str);
    LOGI("Tokenizing prompt: '%s' (length: %d)", prompt_str, prompt_len);
    LOGI("Vocab pointer: %p, Model pointer: %p", (void*)g_vocab, (void*)g_model);

    // Sanitize the UTF-8 string before tokenizing
    std::string sanitized_prompt = sanitizeUTF8(prompt_str, prompt_len);
    const char* sanitized_cstr = sanitized_prompt.c_str();
    const int sanitized_len = sanitized_prompt.length();
    
    // Tokenize prompt - when tokens is NULL, llama_tokenize returns NEGATIVE count
    const int n_prompt_tokens = -llama_tokenize(g_vocab, sanitized_cstr, sanitized_len, nullptr, 0, true, true);
    LOGI("Token count: %d", n_prompt_tokens);
    
    if (n_prompt_tokens <= 0) {
        env->ReleaseStringUTFChars(prompt, prompt_str);
        char error_msg[256];
        snprintf(error_msg, sizeof(error_msg), "Failed to tokenize prompt (got %d tokens)", n_prompt_tokens);
        wirfJavaFehler(env, "java/lang/RuntimeException", error_msg);
        return;
    }
    std::vector<llama_token> tokens(n_prompt_tokens);
    const int actual_tokens = llama_tokenize(g_vocab, sanitized_cstr, sanitized_len, tokens.data(), tokens.size(), true, true);
    if (actual_tokens < 0) {
        env->ReleaseStringUTFChars(prompt, prompt_str);
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       "Failed to tokenize prompt");
        return;
    }
    tokens.resize(actual_tokens);
    env->ReleaseStringUTFChars(prompt, prompt_str);

    const int n_ctx = llama_n_ctx(g_ctx);

    // Check if the context will be exceeded and apply a sliding window for the KV cache
    if (g_n_past + (int)tokens.size() > n_ctx) {
        const int n_discard = n_ctx / 4; // Discard the oldest 25% of the context
        LOGI("Context is full, shifting KV cache by %d tokens", n_discard);

        // Remove the oldest tokens from the sequence
        llama_memory_seq_rm(llama_get_memory(g_ctx), 0, 0, n_discard);
        
        // Shift the remaining tokens
        llama_memory_seq_add(llama_get_memory(g_ctx), 0, n_discard, g_n_past, -n_discard);

        // Update the past tokens count
        g_n_past -= n_discard;
    }

    // Process prompt in batches to handle long inputs
    const int max_batch_size = 512;
    int tokens_processed = 0;
    
    llama_batch batch = llama_batch_init(max_batch_size, 0, 1);

    LOGI("Context size: %d", llama_n_ctx(g_ctx));

    while (tokens_processed < tokens.size()) {
        batch.n_tokens = 0;
        int batch_size = std::min((int)tokens.size() - tokens_processed, max_batch_size);

        for (int i = 0; i < batch_size; i++) {
            batch.token[batch.n_tokens] = tokens[tokens_processed + i];
            batch.pos[batch.n_tokens] = g_n_past + tokens_processed + i;
            batch.n_seq_id[batch.n_tokens] = 1;
            batch.seq_id[batch.n_tokens][0] = 0;
            batch.logits[batch.n_tokens] = (tokens_processed + i == tokens.size() - 1);
            batch.n_tokens++;
        }

        LOGI("Decoding batch starting at position %d with %d tokens", g_n_past + tokens_processed, batch.n_tokens);

        LOGI("Decoding batch: g_n_past=%d, batch_size=%d", g_n_past + tokens_processed, batch.n_tokens);
        int decode_result = llama_decode(g_ctx, batch);
        if (decode_result != 0) {
            LOGE("âŒ DECODE FAILED! Result code: %d", decode_result);
            llama_batch_free(batch);
            wirfJavaFehler(env, "java/lang/RuntimeException",
                           "Failed to decode prompt");
            return;
        }
        tokens_processed += batch_size;
    }

    LOGI("âœ… Decode successful! Processed %d total tokens", tokens_processed);

    // Update position counter after decoding the whole prompt
    g_n_past += tokens.size();

    // Create sampler chain with all parameters
    if (g_sampler) {
        llama_sampler_free(g_sampler);
    }
    
    // Use seed or current time
    uint32_t sampler_seed = (seed >= 0) ? static_cast<uint32_t>(seed) : static_cast<uint32_t>(time(nullptr));
    
    // VOKAB-GRÖSSE ABSICHERN (19.12.2026): die Sampler brauchen die
    // Zahl der Logits (n_vocab). llama.cpp selbst prüft sie nur per
    // GGML_ASSERT (llama-sampler.cpp: GGML_ASSERT(n_vocab > 0)) - ein
    // Assert ist abort() und würde die App still töten. Hier wird der
    // Fehler zur Ausnahme (und damit zur sichtbaren Meldung).
    const int32_t n_vocab = llama_vocab_n_tokens(g_vocab);
    if (n_vocab <= 0) {
        wirfJavaFehler(env, "java/lang/RuntimeException",
                       "Model vocabulary is empty");
        return;
    }

    llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    g_sampler = llama_sampler_chain_init(sparams);
    
    // Add penalties first (applied to logits before sampling)
    if (repeat_penalty != 1.0f || frequency_penalty != 0.0f || presence_penalty != 0.0f) {
        // AENDERUNG llama.cpp (19.12.2026, b13501): der erste Parameter
        // ist seit neuerem die Vokab-Größe (n_vocab).
        llama_sampler_chain_add(g_sampler, llama_sampler_init_penalties(
            n_vocab,                    // n_vocab
            repeat_last_n,              // penalty_last_n
            repeat_penalty,             // penalty_repeat
            frequency_penalty,          // penalty_freq
            presence_penalty            // penalty_present
        ));
    }
    
    // Temperature sampling
    llama_sampler_chain_add(g_sampler, llama_sampler_init_temp(temperature));
    
    // Add advanced samplers if enabled
    if (mirostat == 1) {
        llama_sampler_chain_add(g_sampler, llama_sampler_init_mirostat(
            n_vocab,                    // Use the vocab to get n_vocab
            sampler_seed,
            mirostat_tau,
            mirostat_eta,
            100  // m parameter
        ));
    } else if (mirostat == 2) {
        llama_sampler_chain_add(g_sampler, llama_sampler_init_mirostat_v2(
            sampler_seed,
            mirostat_tau,
            mirostat_eta
        ));
    } else {
        // Standard sampling chain (only if mirostat is disabled)
        if (min_p > 0.0f && min_p < 1.0f) {
            llama_sampler_chain_add(g_sampler, llama_sampler_init_min_p(min_p, 1));
        }
        
        if (typical_p < 1.0f) {
            llama_sampler_chain_add(g_sampler, llama_sampler_init_typical(typical_p, 1));
        }
        
        if (top_k > 0) {
            llama_sampler_chain_add(g_sampler, llama_sampler_init_top_k(top_k));
        }
        
        if (top_p < 1.0f) {
            llama_sampler_chain_add(g_sampler, llama_sampler_init_top_p(top_p, 1));
        }
    }
    
    // Final distribution sampler
    llama_sampler_chain_add(g_sampler, llama_sampler_init_dist(sampler_seed));

    // Generation loop (20.12.2026): der Rückruf läuft sicher über die
    // Schnittstelle, siehe rufeRueckrufAuf - Fehler werden sichtbar
    // gemeldet, statt die App zu töten.
    LOGI("Starting generation loop: max_tokens=%lld", max_tokens);
    for (int i = 0; i < max_tokens && !g_stop_flag; i++) {
        // Sample next token
        LOGI("Sampling token %d, g_n_past=%d", i + 1, g_n_past);
        llama_token new_token_id = llama_sampler_sample(g_sampler, g_ctx, -1);
        LOGI("Sampled token: %d", new_token_id);

        // Check for end of generation (EOS/EOD tokens)
        if (llama_vocab_is_eog(g_vocab, new_token_id)) {
            LOGI("EOS token detected, ending generation.");
            break;
        }

        // Decode token to string
        char buffer[256];
        int32_t length = llama_token_to_piece(g_vocab, new_token_id, buffer, sizeof(buffer), 0, true);
        std::string piece;
        
        if (length > 0) {
            piece = sanitizeUTF8(buffer, length);
        } else {
            piece = "";
        }
        
        // Call Kotlin callback (sicher über die Schnittstelle).
        jstring token_str = env->NewStringUTF(piece.c_str());
        std::string rueckrufGrund;
        bool rueckrufOk =
            rufeRueckrufAuf(env, g_token_callback, token_str, rueckrufGrund);
        env->DeleteLocalRef(token_str);
        if (!rueckrufOk) {
            LOGE("Token-Rückruf gescheitert: %s", rueckrufGrund.c_str());
            // Wie am Funktions-Ende: der globale Rückruf geht raus,
            // der Batch auch - dann wird der Fehler sichtbar gemeldet.
            if (g_token_callback != nullptr) {
                env->DeleteGlobalRef(g_token_callback);
                g_token_callback = nullptr;
            }
            llama_batch_free(batch);
            wirfJavaFehler(env, "java/lang/RuntimeException",
                           std::string("Generation failed: ") + rueckrufGrund);
            return;
        }

        // Prepare next batch
        batch.n_tokens = 0;
        batch.token[batch.n_tokens] = new_token_id;
        batch.pos[batch.n_tokens] = g_n_past;  // Use the tracked position
        batch.n_seq_id[batch.n_tokens] = 1;
        batch.seq_id[batch.n_tokens][0] = 0;
        batch.logits[batch.n_tokens] = true;
        batch.n_tokens++;

        if (llama_decode(g_ctx, batch) != 0) {
            LOGE("Failed to decode after sampling token %d", i + 1);
            break;
        }
        
        // Update position counter after each generated token
        g_n_past++;
    }
    LOGI("Generation loop finished.");

    if (g_token_callback != nullptr) {
        env->DeleteGlobalRef(g_token_callback);
        g_token_callback = nullptr;
    }

    // After generation completion, ensure the KV cache is properly managed
    // In some llama.cpp versions, KV cache management may be needed between generations
    // For chat applications, we want to maintain conversation context
    
    llama_batch_free(batch);
}

extern "C" JNIEXPORT void JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeStop(
    JNIEnv* env, jobject thiz) {
    g_stop_flag = true;
    // When stopping generation, we just set the flag - KV cache management handled by llama.cpp
}

extern "C" JNIEXPORT void JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeFreeModel(
    JNIEnv* env, jobject thiz) {
    
    if (g_sampler) {
        llama_sampler_free(g_sampler);
        g_sampler = nullptr;
    }
    if (g_ctx) {
        llama_free(g_ctx);
        g_ctx = nullptr;
    }
    if (g_model) {
        llama_model_free(g_model);
        g_model = nullptr;
    }
    g_vocab = nullptr;
    g_n_past = 0;  // Reset position counter
    
    LOGI("Model freed");
}

extern "C" JNIEXPORT jint JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeGetTokensUsed(
    JNIEnv* env, jobject thiz) {
    return g_n_past;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeGetContextSize(
    JNIEnv* env, jobject thiz) {
    return g_ctx ? llama_n_ctx(g_ctx) : 0;
}

extern "C" JNIEXPORT void JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeClearContext(
    JNIEnv* env, jobject thiz) {
    if (!g_ctx) {
        LOGE("Cannot clear context: context is null");
        return;
    }
    
    llama_memory_t mem = llama_get_memory(g_ctx);
    if (mem) {
        llama_memory_seq_rm(mem, 0, 0, -1);
        g_n_past = 0;
        LOGI("Context cleared, g_n_past reset to 0");
    } else {
        LOGE("Failed to get memory object from context");
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_write4me_llama_1flutter_1android_LlamaFlutterAndroidPlugin_nativeSetSystemPromptLength(
    JNIEnv* env, jobject thiz, jint length) {
    // Currently not used but available for future smart context management
    LOGI("System prompt length set to: %d tokens (currently unused)", length);
}