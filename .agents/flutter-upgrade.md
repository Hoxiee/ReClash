# Flutter Upgrade Checklist

Read this before changing `FLUTTER_VERSION` in `.github/workflows/build.yaml` or `.fvmrc`. Each entry is a
workaround tied to a Flutter bug: what it does, where it lives, and what has to be true before it can go. Remove an
entry together with its workaround; add one whenever a new workaround is pinned to the SDK.

## Stable cadence

Flutter ships a stable release about once a quarter, three minor versions apart (3.44, 3.47, 3.50). The two minors in
between are beta only, so a fix that lands on `main` reaches the next stable minor, three above the current one.
Hotfix releases (3.50.x) carry only cherry-picks listed in the SDK's `CHANGELOG.md`.

The SDK checkout carries the engine sources under `engine/src/flutter`, so an entry below that names an engine file can
be checked against the new SDK with a plain `diff` of that file between the two checkouts.

## Impeller disabled on Intel macOS release builds

- **Bug:** two failures on Intel (x86_64) Macs under Impeller. On 3.47,
  [flutter/flutter#191538](https://github.com/flutter/flutter/issues/191538): the whole window flickered while
  scrolling or animating, and text could render garbled; the fix is in 3.50. On 3.50.0, #3063: on an iMac 13,2
  (GeForce GTX 675MX, macOS 12.5 installed through OpenCore Legacy Patcher) the app never shows its window. The main
  thread waits inside the engine under the first `order` of `MainFlutterWindow` (`viewWillAppear`) while Metal's
  compiler service builds Impeller's shaders and never answers; no Core starts and no crash report is written.
  `FLTEnableImpeller` set to false in the bundle's `Info.plist` brings it up. Apple Silicon is not affected.
- **Workaround:** the release job for `macos-15-intel` (`arch: amd64`) runs
  `plutil -replace FLTEnableImpeller -bool NO macos/Runner/Info.plist` before `dart setup.dart`, so only the Intel
  DMG falls back to Skia. The checked-in `Info.plist` does not set the key, so local builds and the arm64 DMG keep
  Impeller. The macOS embedder reads the key at launch in `FlutterDartProject.mm` (`enableImpeller`), release
  builds included.
- **Side effect:** Skia on Intel renders blur, shadows and text slightly differently; judge Intel-only visual reports
  against Skia, not Impeller.
- **Remove when:** an Intel DMG built without the step passes both checks on real hardware. It reaches its window on a
  Mac whose GPU supports only the first macOS Metal family, such as a Kepler-era NVIDIA card on an OCLP-patched system.
  Scrolling the proxies and dashboard pages does not flicker on an Intel Mac with its integrated GPU driving the
  built-in display; an external display can switch to the discrete GPU and hide the flicker. Flutter no longer tests on
  Intel Macs from 3.50, so nothing upstream guards against either.

## Impeller disabled on Windows

- **Bug:** [flutter/flutter#193504](https://github.com/flutter/flutter/issues/193504), reported here as #2423. From
  3.47 the Windows embedder enables Impeller by default (`flutter_windows_engine.cc`). On some machines (seen on
  Windows 11 26200 with an Intel Arc integrated GPU) dragging a window edge freezes the window on its last frame:
  the EGL context is lost, no frame of the new size is ever produced, and every later frame is dropped while Dart
  keeps running. A dump shows no thread blocked; hiding and showing the window leaves it white until the app is
  restarted. Upstream could not reproduce it and the issue is still open.
- **3.50 status:** the embedder now asks for OpenGL ES 3 before falling back to ES 2
  ([#191516](https://github.com/flutter/flutter/pull/191516)) and uses offscreen MSAA where implicit MSAA is missing,
  but the freeze was not retested on a machine that reproduced it.
- **Workaround:** `wWinMain` in `windows/runner/main.cpp` calls
  `project.set_impeller_switch(flutter::ImpellerSwitch::Disabled)`, so every Windows build renders with Skia. Release
  builds ignore `FLUTTER_ENGINE_SWITCHES`, so users cannot turn Impeller off themselves.
- **Side effect:** Windows draws Liquid Glass through its Skia fallback, and blur, shadows and text render as Skia
  does; judge Windows visual reports against Skia.
- **Remove when:** a build with Impeller on that SDK survives dragging every window edge for a minute on a machine
  that reproduced the freeze, and the window keeps redrawing. Then delete the call and this entry.

## Linux/NVIDIA requires 3.50.1 or later

- **Bug:** [flutter/flutter#195885](https://github.com/flutter/flutter/issues/195885). Flutter 3.50.0's Linux engine
  composites the first layer through a shader when `glBlitFramebuffer` is unavailable, which includes every NVIDIA
  driver, and offsets that layer by half the window: the window and the disclaimer draw toward the bottom left while
  clicks land where the controls belong. Seen with Skia and Impeller, natively on Wayland and under XWayland.
- **Fix upstream:** flutter/flutter#196083 on `main` (2026-11-07), cherry-picked into 3.50.1. There is no code
  workaround; `test/tool/flutter_pin_test.dart` keeps `FLUTTER_VERSION` at 3.50.1 or newer.
- **Check after a later pin:** build on a Linux host with an NVIDIA GPU and confirm the frame fills the window at
  startup and after a resize, and page transitions show no corrupted layers.

## Group dividers dither under Linux Impeller

- **Bug:** not filed upstream. Impeller's Linux GLES backend draws the device-pixel separators from
  `plugins/prism_ui/lib/list_row_separator.dart` through MSAA; a row whose bottom lands between device pixels shows
  the divider as scattered diagonal dashes, or loses it, when the driver dithers sample positions. Windows renders
  the same rows with Skia (Impeller is disabled there), so the list is clean.
- **Workaround:** the separator paints one zero-width hairline per device pixel, centred on the half-pixel the
  overhang snap already computes, instead of a rect. A hairline on that grid leaves no row partly covered, so the
  MSAA sampler has nothing to dither. The `_PixelRealignment` pass stays for Skia, which does not snap hairlines.
- **Remove when:** an Impeller Linux build draws the snapped rect without dithering. Paint the rect again, then check
  a grouped settings list at 1x and at a fractional window scale.

## Wrong-size back buffer on macOS

- **Bug:** [flutter/flutter#185394](https://github.com/flutter/flutter/issues/185394). `removeSurfaceForSize:` in
  the macOS engine's `FlutterSurfaceManager.mm` hands out the youngest idle cached surface without checking its size.
  When the window flips between sizes while the window server still holds the previous surface, which dragging a
  window edge back and forth does, a request for one size gets a surface of another. Impeller's Metal texture then
  disagrees with its descriptor, the render target drops it, and `Canvas::SetupRenderPass` dereferences a null
  texture on the raster thread. Debug builds log `The texture and its descriptor disagree about its size` and
  `Store action needs resolve but no valid resolve texture specified` first; release builds just crash.
- **Fix upstream:** [flutter/flutter#192522](https://github.com/flutter/flutter/pull/192522), still open; 3.50.1
  ships the same `FlutterSurfaceManager.mm` as 3.47.9, whose `removeSurfaceForSize:` compares only the first cached
  surface's size.
- **Workaround:** `BackBufferCacheGuard` in the `window` plugin's
  `macos/window/Sources/window/BackBufferCacheGuard.swift`, installed from `WindowPlugin.register`, replaces
  `-[FlutterBackBufferCache removeSurfaceForSize:]` at runtime and answers nil when the cached surface is not the
  requested size, so the engine allocates a new one. It does nothing if the engine no longer has that class or
  selector.
- **Remove when:** `FLUTTER_VERSION` moves to a stable that contains #192522 (check the SDK `CHANGELOG.md` for a
  3.50.x cherry-pick). Before dropping the guard, run a debug build without it on that SDK and drag a window edge
  back and forth for a minute; neither validation line may appear.

## Windows view visibility forwarded by the runner

- **Bug:** the Windows embedder's `WindowsLifecycleManager` counts the Flutter view as a window of its own and keeps
  it visible until the view is sized to zero. Hiding the top-level window never resizes the view, and the `window`
  plugin keeps it sized while minimized, so the app was never told `hidden`: animations kept rendering in the tray
  and `appVisibleProvider` stayed true.
- **Workaround:** `WindowPluginForwardVisibility` in the `window` plugin's
  `windows/include/window/window_plugin_runner.h` hands the top-level window's `WM_SHOWWINDOW` and `WM_SIZE` to
  `ProcessExternalWindowMessage` for the view's HWND, so the view shows and hides with its window.
  `FlutterWindow::MessageHandler` in `windows/runner/flutter_window.cpp` calls it before `HandleTopLevelWindowProc`;
  the Flutter runner template has no such call, so keep it when regenerating the runner.
- **Remove when:** the engine hides the view together with its top-level window; `windows_lifecycle_manager.cc` is
  unchanged from 3.47.9 to 3.50.1. Check with the proxy running and the window focused: hiding it to the tray and
  minimizing it must each log `AppLifecycleState.hidden`.

## macOS activation resumes a hidden window

- **Bug:** `handleWillBecomeActive` in the macOS engine's `FlutterEngine.mm` resumes when any window in
  `NSApp.windows` is visible, and the tray's `NSStatusBarWindow` always is. Activating the app while its window was
  minimized or hidden, such as Cmd-Tab back to a minimized window, reported `resumed`, and the next deactivation
  `inactive`, so frames ran until the window was shown again.
- **Workaround:** the `window` plugin observes will-become-active and will-resign-active and, once the engine has
  answered, sends `AppLifecycleState.hidden` on `flutter/lifecycle` while its window is not visible
  (`applicationActivityChanged` in `WindowPlugin.swift`). A window brought back without another activation change
  would then wait on an occlusion notification macOS does not always post, keeping its last frame, so `show` and a
  deminiaturize hand the state back (`windowBecameVisible`).
- **Remove when:** the engine ignores status item windows on activation; 3.50.1's `handleWillBecomeActive` still
  resumes for any visible window. Check without the workaround: minimize the window, switch to another app, then
  Cmd-Tab back without restoring it; the log must stay at `AppLifecycleState.hidden`.

## Linux minimize on Wayland reads as inactive

- **Bug:** the Linux engine reports `hidden` for `GDK_WINDOW_STATE_ICONIFIED`, but xdg-shell has no minimized state,
  so GTK 3 never sets it on Wayland. A minimized window reported only its focus loss, as `inactive`, and kept
  rendering at the display rate (GNOME 46).
- **Workaround:** the `window` plugin's Linux `minimize` records the time, and a focus loss within 500 ms of it sends
  `AppLifecycleState.hidden`. Its `window-state-event` handler is connected after the engine's, so that message
  follows the engine's `inactive`; the compositor focuses the window when it restores it, which the engine reports as
  `resumed`. A minimize the compositor starts itself (Super+H, the dock) is not covered.
- **Remove when:** the Linux engine reports minimized windows on Wayland, which needs GTK 4 or xdg-shell's
  `suspended` state; 3.50.1's `fl_window_state_monitor.cc` still reads only `GDK_WINDOW_STATE_ICONIFIED`. Check in a
  GNOME Wayland session without the workaround: minimizing from the caption button must log
  `AppLifecycleState.hidden`.

## Linux window black after it is shown again on Wayland

- **Bug:** not filed upstream yet. GTK destroys a toplevel's Wayland surface when the window is hidden and makes a new
  one when it is shown. `FlViewRendererSubsurface` in the Linux engine moves its subsurface to the new surface from its
  `map` and `size_allocate` handlers, but `map` runs before GDK has made the surface, so a window shown again at the
  size it had gets no subsurface: the view paints its background and nothing else until the window is resized.
  Hiding to the tray and showing again left the window black (3.50.0, GNOME 46 Wayland).
- **Workaround:** the `window` plugin's `map-event` handler (`queue_resize_tree` in
  `plugins/window/linux/window_plugin.cc`) queues a resize of every widget under the Flutter view once the surface
  exists, so the renderer is allocated again even at an unchanged size.
- **Remove when:** `fl_view_renderer_subsurface.cc` finds the new parent surface without an allocation. Check in a
  GNOME Wayland session without the workaround: close the window to the tray, show it from the tray at the same
  size; it must draw.

## Linux Wayland subsurface deadlock

- **Bug:** [flutter/flutter#196529](https://github.com/flutter/flutter/issues/196529), fixed on `master` by
  [flutter/flutter#196945](https://github.com/flutter/flutter/pull/196945) (commit `7a76e165`, 2026-11-24) and not
  in 3.50.1. The Linux engine's `FlViewRendererSubsurface` creates its Wayland subsurface with `wl_subsurface_set_sync`
  and presents a frame while holding `frame_mutex`. A synchronized subsurface only reaches the compositor with a parent
  surface commit, the EGL Wayland driver blocks in `eglSwapBuffers` until that happens, and the GTK thread is already
  blocked in `size_allocate` on that same `frame_mutex` waiting for the frame. Any resize, such as niri's
  `toggle-column-tabbed-display` (Super+W), freezes the window; the engine's 100 ms wait timeout is never reached
  because it sits behind the mutex. Seen on NVIDIA and on Mesa V3D.
- **Workaround:** `linux/runner/wayland_subsurface.cc` defines `wl_proxy_marshal_array_flags` in the runner and
  `-rdynamic` exports it, so libwayland-client's internal call is interposed; the one `wl_subsurface.set_sync` request
  is forwarded as `set_desync`, and every other request passes through unchanged. A desynchronized subsurface presents
  without the parent commit, so the present returns and GTK is released.
- **Side effect:** during a resize the subsurface is not latched to the toplevel commit, so its content can lag the
  window edge by a frame. Upstream's fix instead keeps the resize synchronized and moves the present out of the mutex.
- **Remove when:** the pinned SDK's `fl_view_renderer_subsurface.cc` contains `presented_width` (the #196945 fix).
  Delete the runner source and the `-rdynamic`/`${CMAKE_DL_LIBS}` lines with it, then on NVIDIA Wayland toggle a
  tabbed column repeatedly; the window must keep drawing.

## Liquid glass saves around the transform of a blurring layer

- **Bug:** not filed upstream. From 3.47 Impeller scales a `saveLayer`'s image filter by a transform set inside the
  layer that is still in effect when the layer is restored. A host's capture shrinks each pane's slot inside the
  layer that blurs it, so its blur vanished at a quarter scale and spread half again as far at 1.5.
- **Workaround:** `_LiquidGlassHostLayer._snapshot` sets each slot's transform inside a `save` of its own, and each
  band's offset, restored before the layer is.
- **Remove when:** a test fails on an SDK that has the bug and passes on the new one without the `save`s. The
  frosted-pane case of `test/widgets/liquid_glass_host_test.dart` cannot decide it: under
  `flutter test --enable-impeller` it passes without the band offset's `save` on both 3.47.9 and 3.50.0. The slot's
  `save` also scopes its `clipRect`, so it stays whatever the engine does.

## Merged UI and platform threads

3.50 merges the UI and platform threads on desktop. A platform-channel or FRB handler now runs where frames are
produced, so keep blocking native work off it: the window, tray and proxy handlers stay quick, and the Rust API keeps
its calls asynchronous. This is a behavior change to watch, not a workaround: check frame pacing while moving,
minimizing and hiding the window, and while the tray menu opens.
