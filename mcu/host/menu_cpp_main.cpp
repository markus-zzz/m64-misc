/* Host demo: C++ menu on top of the ncurses OSD mock. */
#include <ncurses.h>

#include <cstdint>
#include <cstdio>

#include "json_glaze.h"
#include "menu.h"

extern "C" {
#include "osd.h"
#include "osd_host.h"
}

// Bus writes are logged to bus.log (follow with `tail -f bus.log` in another
// terminal); stdout/stderr can't be used while ncurses owns the screen.
static FILE *log = std::fopen("bus.log", "w");
static void bus_write(uint32_t addr, uint32_t value) {
  if (!log)
    return;
  std::fprintf(log, "0x%08x = 0x%08x\n", static_cast<unsigned>(addr), static_cast<unsigned>(value));
  std::fflush(log);
}

static void bus_write_file(uint32_t addr, const std::string &path) {
  if (!log)
    return;
  std::fprintf(log, "0x%08x <= file %s\n", static_cast<unsigned>(addr), path.c_str());
  std::fflush(log);
}

int main(int argc, char **argv) {
  JsonCore core;
  if (argc > 1 && json_glaze_read_file(argv[1], core) < 0)
    return 1;

  using namespace m64;
  MenuSystem sys;
  bool quit = false;

  Menu &main_menu = sys.create(nullptr, "Main Menu");
  Menu &load_menu = sys.create(&main_menu, "Core Browser");
  Menu &core_menu = sys.create(&main_menu, "Core Menu");
  Menu &sett_menu = sys.create(&main_menu, "Settings Menu");
  Menu &tool_menu = sys.create(&main_menu, "Tools Menu");

  //
  // Populate Main Menu
  //

  main_menu.addItem<MenuItemAction>("Load Core", [&](MenuItemAction &) { sys.jumpTo(load_menu); });
  main_menu.addItem<MenuItemAction>("Core Control",
                                    [&](MenuItemAction &) { sys.jumpTo(core_menu); });
  main_menu.addItem<MenuItemAction>("Settings", [&](MenuItemAction &) { sys.jumpTo(sett_menu); });
  main_menu.addItem<MenuItemAction>("Tools", [&](MenuItemAction &) { sys.jumpTo(tool_menu); });
  main_menu.addItem<MenuItemAction>("Restart", [&](MenuItemAction &) { /* Do a restart */
                                                                       quit = true;
  });
  main_menu.addItem<MenuItemAction>("Power Off", [&](MenuItemAction &) { /* Do a power off */
                                                                         quit = true;
  });

  //
  // Populate Settings Menu
  //
  for (int port = 0; port < 4; port++) {
    sett_menu.addItem<MenuItemList>(
        "LED Color Controller Port #" + std::to_string(port),
        std::vector<std::string>{"off", "red", "green", "blue"}, [port](MenuItemList &item) {
          osd_host_status("LED port %d -> option %zu", port, item.optIndex());
        });
  }

  //
  // Populate Core Menu from JSON
  //
  for (const auto &it : core.menu) {
    // JsonMenuItemAction
    if (auto *jAction = std::get_if<JsonMenuItemAction>(&it)) {
      auto onAction = [jAction](MenuItemAction &) { bus_write(jAction->address, jAction->value); };
      core_menu.addItem<MenuItemAction>(jAction->label, onAction);
    }
    // JsonMenuItemList
    else if (auto *jList = std::get_if<JsonMenuItemList>(&it)) {
      std::vector<std::string> itemLabels;
      std::vector<uint32_t> itemValues;
      for (auto &item : jList->items) {
        itemLabels.push_back(item.label);
        itemValues.push_back(item.value);
      }
      uint32_t address = jList->address;
      auto onAction = [address, itemValues](MenuItemList &item) {
        bus_write(address, itemValues[item.optIndex()]);
      };
      core_menu.addItem<MenuItemList>(jList->label, itemLabels, onAction);
    }
    // JsonMenuItemBrowser
    else if (auto *jBrowser = std::get_if<JsonMenuItemBrowser>(&it)) {
      MenuFileBrowser &browser =
          sys.create<MenuFileBrowser>(&core_menu, jBrowser->label + " - Browser");
      auto onAction = [&sys, &browser, address = jBrowser->address, basedir = jBrowser->basedir,
                       extensions = jBrowser->extensions](MenuItemAction &) {
        auto onOpen = [&sys, address](const std::string &path) {
          bus_write_file(address, path);
          sys.back();
        };
        browser.browse(basedir, extensions, onOpen);
        sys.jumpTo(browser);
      };
      core_menu.addItem<MenuItemAction>(jBrowser->label, onAction);
    }
  }
  core_menu.addItem<MenuItemAction>("Reset Core",
                                    [&](MenuItemAction &) { /* Reset the current core */ });

  osd_enable(1);
  sys.draw();
  while (!quit) {
    switch (osd_host_getkey()) {
    case KEY_UP:
    case 'k':
      sys.up();
      break;
    case KEY_DOWN:
    case 'j':
      sys.down();
      break;
    case '\n':
    case KEY_ENTER:
    case ' ':
      sys.select();
      break;
    case KEY_BACKSPACE:
    case 127:
    case 27:
      sys.back();
      break;
    case 'q':
      quit = true;
      break;
    default:
      break;
    }
    sys.draw();
  }
  osd_enable(0);
  return 0;
}
