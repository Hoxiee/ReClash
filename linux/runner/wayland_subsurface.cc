#include <dlfcn.h>

#include <cstdint>
#include <cstring>

// flutter/flutter#196529: the 3.50 Linux engine's synchronized FlView
// subsurface deadlocks a blocking EGL Wayland present against the GTK resize
// wait. Forward set_sync as set_desync; see .agents/flutter-upgrade.md.

extern "C" {
struct wl_proxy;
struct wl_interface;
union wl_argument;

extern const struct wl_interface wl_subsurface_interface;

const char* wl_proxy_get_class(struct wl_proxy* proxy);
}

namespace {

constexpr uint32_t kWlSubsurfaceSetSync = 4;
constexpr uint32_t kWlSubsurfaceSetDesync = 5;

using MarshalArrayFlags = struct wl_proxy* (*)(
    struct wl_proxy* proxy,
    uint32_t opcode,
    const struct wl_interface* interface,
    uint32_t version,
    uint32_t flags,
    union wl_argument* args);

bool isSetSubsurfaceSync(struct wl_proxy* proxy,
                         uint32_t opcode,
                         const struct wl_interface* interface) {
  if (opcode != kWlSubsurfaceSetSync) {
    return false;
  }
  if (interface != nullptr) {
    return interface == &wl_subsurface_interface;
  }
  return proxy != nullptr &&
         std::strcmp(wl_proxy_get_class(proxy), "wl_subsurface") == 0;
}

}  // namespace

extern "C" struct wl_proxy* wl_proxy_marshal_array_flags(
    struct wl_proxy* proxy,
    uint32_t opcode,
    const struct wl_interface* interface,
    uint32_t version,
    uint32_t flags,
    union wl_argument* args) {
  static const auto real = reinterpret_cast<MarshalArrayFlags>(
      dlsym(RTLD_NEXT, "wl_proxy_marshal_array_flags"));
  if (real == nullptr) {
    return nullptr;
  }
  if (isSetSubsurfaceSync(proxy, opcode, interface)) {
    opcode = kWlSubsurfaceSetDesync;
  }
  return real(proxy, opcode, interface, version, flags, args);
}
