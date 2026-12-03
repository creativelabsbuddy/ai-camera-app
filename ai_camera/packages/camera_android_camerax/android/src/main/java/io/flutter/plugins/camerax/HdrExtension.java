// AI Camera fork (v11.71): CameraX HDR Extension for Normal photo mode.
// The app turns it on/off over the extras channel ("setHdr") BEFORE it opens
// a camera; it applies at the next bind. It is used ONLY when:
//   - the app wants it (flag kNormalHdrExtension, Normal mode, Photo),
//   - the device's vendor HDR extension is available for that camera,
//   - ImageAnalysis is supported in HDR mode (live frame analysis features
//     keep working) and no VideoCapture is being bound.
// Otherwise (or if binding with HDR throws) the plain selector is used —
// the exact pre-v11.71 path. See FORK.md.
package io.flutter.plugins.camerax;

import android.content.Context;
import androidx.annotation.NonNull;
import androidx.camera.core.CameraSelector;
import androidx.camera.core.UseCase;
import androidx.camera.extensions.ExtensionMode;
import androidx.camera.extensions.ExtensionsManager;
import androidx.camera.lifecycle.ProcessCameraProvider;
import androidx.camera.video.VideoCapture;
import androidx.core.content.ContextCompat;
import com.google.common.util.concurrent.ListenableFuture;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

final class HdrExtension {
  /** The app wants HDR for the next camera bind. */
  static volatile boolean wanted = false;

  static volatile ExtensionsManager manager;

  /**
   * Last decision: off | not_ready | video | unsupported | no_analysis |
   * active | bind_failed | error | init_failed.
   */
  static volatile String state = "off";

  private static CameraSelector sessionBase;
  private static CameraSelector sessionSelector;
  private static final Set<UseCase> bound = new LinkedHashSet<>();

  private HdrExtension() {}

  /** Loads the ExtensionsManager once; [done] runs when ready or failed. */
  static void prepare(@NonNull Context ctx, @NonNull Runnable done) {
    if (manager != null) {
      done.run();
      return;
    }
    try {
      final ListenableFuture<ProcessCameraProvider> pf = ProcessCameraProvider.getInstance(ctx);
      pf.addListener(
          () -> {
            try {
              final ListenableFuture<ExtensionsManager> ef =
                  ExtensionsManager.getInstanceAsync(ctx, pf.get());
              ef.addListener(
                  () -> {
                    try {
                      manager = ef.get();
                    } catch (Exception e) {
                      state = "init_failed";
                    }
                    done.run();
                  },
                  ContextCompat.getMainExecutor(ctx));
            } catch (Exception e) {
              state = "init_failed";
              done.run();
            }
          },
          ContextCompat.getMainExecutor(ctx));
    } catch (Exception e) {
      state = "init_failed";
      done.run();
    }
  }

  private static boolean hasVideo(List<? extends UseCase> useCases) {
    for (UseCase u : useCases) {
      if (u instanceof VideoCapture) return true;
    }
    return false;
  }

  /**
   * The selector to bind with. Decided once per camera session (until
   * unbindAll) so later binds (e.g. the analysis stream) use the same one.
   */
  static synchronized CameraSelector select(
      @NonNull CameraSelector base, @NonNull List<? extends UseCase> useCases) {
    if (base == sessionBase && sessionSelector != null) {
      return sessionSelector;
    }
    CameraSelector out = base;
    String st;
    final ExtensionsManager m = manager;
    if (!wanted) {
      st = "off";
    } else if (m == null) {
      st = "not_ready";
    } else if (hasVideo(useCases)) {
      st = "video";
    } else {
      try {
        if (!m.isExtensionAvailable(base, ExtensionMode.HDR)) {
          st = "unsupported";
        } else if (!m.isImageAnalysisSupported(base, ExtensionMode.HDR)) {
          st = "no_analysis"; // live frame features need analysis → no HDR
        } else {
          out = m.getExtensionEnabledCameraSelector(base, ExtensionMode.HDR);
          st = "active";
        }
      } catch (Exception e) {
        st = "error";
        out = base;
      }
    }
    state = st;
    sessionBase = base;
    sessionSelector = out;
    return out;
  }

  /** HDR bind threw: everything goes back to the plain selector. */
  static synchronized List<UseCase> fellBack(List<? extends UseCase> adding) {
    state = "bind_failed";
    sessionSelector = sessionBase;
    final List<UseCase> all = new ArrayList<>(bound);
    for (UseCase u : adding) {
      if (!all.contains(u)) all.add(u);
    }
    return all;
  }

  static synchronized void onBound(List<? extends UseCase> useCases) {
    bound.addAll(useCases);
  }

  static synchronized void onUnbind(List<? extends UseCase> useCases) {
    bound.removeAll(useCases);
  }

  static synchronized void onUnbindAll() {
    bound.clear();
    sessionBase = null;
    sessionSelector = null;
  }
}
