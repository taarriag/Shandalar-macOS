// ShandalarWindowed.dylib: makes the bundled DOSBox-X usable in a window.
//
// Problem: DOSBox-X's Metal output (2026.07.02) never fills in sdl.clip, the area
// where the picture is. In a window every click is therefore "outside the picture"
// and is dropped; full screen works only because it grabs the mouse without a click.
//
// This add-on (injected only in windowed mode, original files untouched) handles
// the mouse itself: the Mac pointer drives the Windows 98 pointer directly, with no
// grabbing. Windows 98 only accepts relative motion, so the add-on finds where the
// guest keeps its pointer position and keeps correcting until both agree.
// It also keeps the window at a whole multiple of the game's picture size, and hides
// the Mac pointer while it is over the picture, where the game draws its own.
//
// Environment: SHANDALAR_WINDOW_SCALE=1..4, SHANDALAR_WINDOW_SIZE=1024x768 (or the
// smaller size the game was told to run at).
#include <ApplicationServices/ApplicationServices.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <deque>
#include <vector>

namespace {
int game_w = 1024, game_h = 768;  // the game's picture size
constexpr int kPatience = 120;   // ms to wait for the guest to apply a motion
constexpr int kTitleBar = 28;    // height of the Mac window's title bar
constexpr uint32_t kMotion = 0x400, kDown = 0x401, kUp = 0x402;  // SDL2 event types

struct SdlWindow;
struct Rect { int x, y, w, h; };
// The leading fields of SDL2's mouse and window events, which share this layout.
struct SdlEvent {
  uint32_t type, timestamp, window_id, which;
  union {
    struct { uint32_t state; int32_t x, y; } motion;
    struct { uint8_t button, state, clicks, pad; int32_t x, y; } button;
  };
};

// Functions and variables of the running DOSBox-X, found by name.
struct {
  bool *cursor_locked;
  uint8_t **memory;
  void (*moved)(float, float, float, float, bool);
  void (*pressed)(uint8_t);
  void (*released)(uint8_t);
  bool (*is_locked)();
  bool (*is_fullscreen)();
  unsigned long (*read_crtc)(unsigned long, unsigned long);
  unsigned long (*total_pages)();
  void (*add_tick)(void (*)());
  void (*set_filter)(int (*)(void *, SdlEvent *), void *);
  uint32_t (*global_mouse)(int *, int *);
  uint32_t (*window_flags)(SdlWindow *);
  void (*get_position)(SdlWindow *, int *, int *);
  SdlWindow *(*window_from_id)(uint32_t);
  void (*get_size)(SdlWindow *, int *, int *);
  void (*set_size)(SdlWindow *, int, int);
  void (*set_position)(SdlWindow *, int, int);
  void (*set_resizable)(SdlWindow *, int);
  int (*display_index)(SdlWindow *);
  int (*usable_bounds)(int, Rect *);
} dbx;

template <typename T> bool Find(T &slot, const char *name) {
  slot = reinterpret_cast<T>(dlsym(RTLD_MAIN_ONLY, name));
  if (!slot) fprintf(stderr, "Shandalar windowed: %s not found\n", name);
  return slot != nullptr;
}

// "Guest" is Windows 98 inside DOSBox-X. Mouse work waiting to reach it, in order.
struct Item { enum { kMove, kPress, kRelease } kind; int x, y; uint8_t button; };
std::deque<Item> queue;
int scale = 1;  // the multiplier asked for

// The motion sent last: how long to wait for it, and where the pointer was before it.
int wait_ticks = 0, tries = 0;
int last_x = -1, last_y = -1;
bool moving = false;

// Where the guest's memory holds its pointer position (two 16-bit words), and how far
// the search for it is: not started, at a corner (0, 1, ...), or done.
constexpr int kNotStarted = -1, kFound = 100;
std::vector<uint32_t> found;
int find_phase = kNotStarted, find_ticks = 0, retry_ticks = 0;

void Send(int dx, int dy) {
  const bool was = *dbx.cursor_locked;
  *dbx.cursor_locked = true;  // DOSBox-X forwards motion only when "locked"
  dbx.moved(dx, dy, 0, 0, true);
  *dbx.cursor_locked = was;
}

bool Holds(uint32_t address, int x, int y) {
  const uint16_t *p = reinterpret_cast<uint16_t *>(*dbx.memory + address);
  return p[0] == x && p[1] == y;
}

// The video card's copy of the pointer position. It is not always exact, so it
// only helps to find the real one.
int HardwareX() { return int((dbx.read_crtc(0x46, 1) & 7) << 8 | dbx.read_crtc(0x47, 1)); }
int HardwareY() { return int((dbx.read_crtc(0x48, 1) & 7) << 8 | dbx.read_crtc(0x49, 1)); }

// Pushes the guest pointer into the corners and keeps the addresses that always
// hold the corner's coordinates. Takes about 0.3 s, once per launch.
void FindPointer() {
  static const int corners[][2] = {{1, 1}, {1, 0}, {0, 1}, {0, 0}, {1, 1}};
  if (find_phase == kNotStarted) {
    if (retry_ticks-- > 0 || !(dbx.read_crtc(0x45, 1) & 1)) return;  // no pointer yet
    find_phase = 0;
    find_ticks = 0;
    found.clear();
  }
  const int right = corners[find_phase][0], bottom = corners[find_phase][1];
  const int x = right ? game_w - 1 : 0, y = bottom ? game_h - 1 : 0;
  // Push until the video card's copy of the position is there, then let it settle.
  static int settle = 0;
  const bool there = abs(HardwareX() - x) <= 1 && abs(HardwareY() - y) <= 1;
  if (!there) settle = 0;
  if (!there && find_ticks % 10 == 0) Send(right ? 120 : -120, bottom ? 120 : -120);
  if (++find_ticks < 400 && (!there || ++settle < 30)) return;
  find_ticks = settle = 0;
  std::vector<uint32_t> next;
  if (find_phase == 0) {
    const uint32_t size = uint32_t(dbx.total_pages() * 4096);
    for (uint32_t a = 0; a + 4 <= size; a += 2)
      if (Holds(a, x, y)) next.push_back(a);
  } else {
    for (uint32_t a : found)
      if (Holds(a, x, y)) next.push_back(a);
  }
  found = next;
  if (getenv("SHANDALAR_WINDOW_DEBUG"))
    fprintf(stderr, "Shandalar windowed: phase %d hw %d,%d found %zu\n", find_phase,
            HardwareX(), HardwareY(), found.size());
  if (found.empty()) {
    find_phase = kNotStarted;
    retry_ticks = 1000;  // Windows is still starting; try again in a second
  } else if (++find_phase == sizeof(corners) / sizeof(*corners)) {
    fprintf(stderr, "Shandalar windowed: mouse ready (%zu)\n", found.size());
    find_phase = kFound;
  }
}

// Reads the guest's pointer position, preferring the copy that agrees with the card.
bool GuestPosition(int *x, int *y) {
  if (find_phase != kFound) return false;
  const uint16_t *first = nullptr;
  for (uint32_t a : found) {
    const uint16_t *p = reinterpret_cast<uint16_t *>(*dbx.memory + a);
    if (p[0] >= game_w || p[1] >= game_h) continue;
    if (!first) first = p;
    if (abs(p[0] - HardwareX()) < 64 && abs(p[1] - HardwareY()) < 64) { first = p; break; }
  }
  if (!first) return false;
  *x = first[0];
  *y = first[1];
  return true;
}

// Windows 98 doubles any motion of three or more units, so halve those.
int Step(int distance) {
  const int size = abs(distance);
  int step = size <= 2 ? size : size < 6 ? 2 : size / 2;
  if (step > 120) step = 120;
  return distance < 0 ? -step : step;
}

SdlWindow *GameWindow() {
  SdlWindow *window = dbx.window_from_id(1);
  for (uint32_t id = 2; !window && id < 6; id++) window = dbx.window_from_id(id);
  return window;
}

// Every 20 ms: makes the window the biggest multiple of the picture that
// is not above `scale` and fits the screen, and centres it once.
void KeepWindowSize() {
  static int ticks = 0;
  static bool placed = false;
  if (ticks++ % 20) return;
  SdlWindow *window = GameWindow();
  if (!window || dbx.is_fullscreen()) return;
  int fit = scale;
  Rect area;
  const bool known = dbx.usable_bounds(dbx.display_index(window), &area) == 0;
  while (known && fit > 1 && (fit * game_w > area.w || fit * game_h + kTitleBar > area.h)) fit--;
  int w = 0, h = 0;
  dbx.get_size(window, &w, &h);
  if (w != fit * game_w || h != fit * game_h) dbx.set_size(window, fit * game_w, fit * game_h);
  if (!placed && known) {
    placed = true;
    dbx.set_resizable(window, 0);
    dbx.set_position(window, area.x + (area.w - fit * game_w) / 2,
                     area.y + kTitleBar + (area.h - kTitleBar - fit * game_h) / 2);
  }
}

// Hides the Mac pointer while it is over the picture of the active game window, and
// shows it again as soon as it leaves, another app is used, or the mouse is not ready.
// Checked from the pointer's position, so it does not depend on mouse events arriving.
void KeepPointerHidden() {
  static bool hidden = false;
  static int ticks = 0;
  if (ticks++ % 10) return;
  constexpr uint32_t kInputFocus = 0x200;  // SDL_WINDOW_INPUT_FOCUS
  bool hide = false;
  SdlWindow *window = GameWindow();
  if (window && find_phase == kFound && !dbx.is_locked() && !dbx.is_fullscreen() &&
      (dbx.window_flags(window) & kInputFocus)) {
    int x = 0, y = 0, left = 0, top = 0, w = 0, h = 0;
    dbx.global_mouse(&x, &y);
    dbx.get_position(window, &left, &top);
    dbx.get_size(window, &w, &h);
    hide = x >= left && y >= top && x < left + w && y < top + h;
  }
  if (hide == hidden) return;
  hidden = hide;
  if (hide) CGDisplayHideCursor(kCGNullDirectDisplay);
  else CGDisplayShowCursor(kCGNullDirectDisplay);
}

// Runs every emulated millisecond on DOSBox-X's main thread.
void Tick() {
  KeepWindowSize();
  KeepPointerHidden();
  if (dbx.is_locked() || dbx.is_fullscreen()) { queue.clear(); return; }
  if (find_phase != kFound) { FindPointer(); return; }
  int x = -1, y = -1;
  const bool known = GuestPosition(&x, &y);
  // After a motion packet, wait until the guest has applied it (or ignored it).
  if (wait_ticks > 0 && (--wait_ticks > 0) && (!moving || (x == last_x && y == last_y))) return;
  moving = false;
  if (queue.empty()) return;
  const Item item = queue.front();
  static const bool debug = getenv("SHANDALAR_WINDOW_DEBUG") != nullptr;
  if (debug)
    fprintf(stderr, "Shandalar windowed: at %d,%d hw %d,%d want %d,%d kind %d tries %d waited %d\n", x, y,
            HardwareX(), HardwareY(), item.x, item.y, item.kind, tries, kPatience - wait_ticks);
  if (known && (x != item.x || y != item.y) && tries < 4) {
    Send(Step(item.x - x), Step(item.y - y));
    wait_ticks = kPatience;
    moving = true;
    // Count only attempts that change nothing (the game may confine its pointer).
    tries = x == last_x && y == last_y ? tries + 1 : 0;
    last_x = x;
    last_y = y;
    return;
  }
  tries = 0;
  last_x = last_y = -1;
  if (item.kind == Item::kPress) dbx.pressed(item.button);
  if (item.kind == Item::kRelease) dbx.released(item.button);
  if (item.kind != Item::kMove) wait_ticks = 50;  // long enough for the game to notice
  queue.pop_front();
}

int Clamp(int value, int limit) { return value < 0 ? 0 : value >= limit ? limit - 1 : value; }

// Takes mouse events before DOSBox-X sees them. Returns 0 to consume an event.
int Filter(void *, SdlEvent *event) {
  if (event->type < kMotion || event->type > kUp || event->window_id == 0) return 1;
  if (dbx.is_locked() || dbx.is_fullscreen()) return 1;
  SdlWindow *window = dbx.window_from_id(event->window_id);
  int w = 0, h = 0;
  if (window) dbx.get_size(window, &w, &h);
  if (w <= 0 || h <= 0) return 1;
  const bool motion = event->type == kMotion;
  const int ex = motion ? event->motion.x : event->button.x;
  const int ey = motion ? event->motion.y : event->button.y;
  Item item = {Item::kMove, Clamp(ex * game_w / w, game_w), Clamp(ey * game_h / h, game_h), 0};
  if (motion) {
    if (!queue.empty() && queue.back().kind == Item::kMove) queue.back() = item;
    else queue.push_back(item);
    return 0;
  }
  if (event->button.button < 1 || event->button.button > 3) return 0;
  // SDL counts left, middle, right from 1; DOSBox-X counts left, right, middle from 0.
  static const uint8_t buttons[] = {0, 0, 2, 1};
  item.kind = event->type == kDown ? Item::kPress : Item::kRelease;
  item.button = buttons[event->button.button];
  queue.push_back(item);
  return 0;
}

__attribute__((constructor)) void Start() {
  const char *setting = getenv("SHANDALAR_WINDOW_SCALE");
  if (!setting) return;
  scale = atoi(setting);
  if (scale < 1 || scale > 4) scale = 1;
  const char *size = getenv("SHANDALAR_WINDOW_SIZE");
  if (size && (sscanf(size, "%dx%d", &game_w, &game_h) != 2 || game_w < 320 || game_h < 200)) {
    game_w = 1024;
    game_h = 768;
  }
  bool ok = Find(dbx.cursor_locked, "user_cursor_locked");
  ok &= Find(dbx.memory, "MemBase");
  ok &= Find(dbx.moved, "_Z17Mouse_CursorMovedffffb");
  ok &= Find(dbx.pressed, "_Z19Mouse_ButtonPressedh");
  ok &= Find(dbx.released, "_Z20Mouse_ButtonReleasedh");
  ok &= Find(dbx.is_locked, "_Z14Mouse_IsLockedv");
  ok &= Find(dbx.is_fullscreen, "_Z16GFX_IsFullscreenv");
  ok &= Find(dbx.read_crtc, "_Z16SVGA_S3_ReadCRTCmm");
  ok &= Find(dbx.total_pages, "_Z14MEM_TotalPagesv");
  ok &= Find(dbx.add_tick, "_Z20TIMER_AddTickHandlerPFvvE");
  ok &= Find(dbx.set_filter, "SDL_SetEventFilter");
  ok &= Find(dbx.global_mouse, "SDL_GetGlobalMouseState");
  ok &= Find(dbx.window_flags, "SDL_GetWindowFlags");
  ok &= Find(dbx.get_position, "SDL_GetWindowPosition");
  ok &= Find(dbx.window_from_id, "SDL_GetWindowFromID");
  ok &= Find(dbx.get_size, "SDL_GetWindowSize");
  ok &= Find(dbx.set_size, "SDL_SetWindowSize");
  ok &= Find(dbx.set_position, "SDL_SetWindowPosition");
  ok &= Find(dbx.set_resizable, "SDL_SetWindowResizable");
  ok &= Find(dbx.display_index, "SDL_GetWindowDisplayIndex");
  ok &= Find(dbx.usable_bounds, "SDL_GetDisplayUsableBounds");
  if (!ok) {
    fprintf(stderr, "Shandalar windowed: this DOSBox-X build is not supported\n");
    return;
  }
  dbx.add_tick(Tick);
  dbx.set_filter(Filter, nullptr);
  fprintf(stderr, "Shandalar windowed: on, %dx%d at %dx\n", game_w, game_h, scale);
}
}  // namespace
