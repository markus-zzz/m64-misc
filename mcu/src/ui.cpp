extern "C" {
#include "fpga_spi.h"
#include "leds.h"
#include "osd.h"
#include <stdlib.h>
#include <string.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/reboot.h>
}

#include "json_glaze.h"
#include "menu.h"

#define UI_STACK_SIZE 4096
#define UI_PRIO 5

#define N64_CTRLR_START 0x10000000
#define N64_CTRLR_A 0x80000000
#define N64_CTRLR_B 0x40000000
#define N64_CTRLR_DPAD_UP 0x08000000
#define N64_CTRLR_DPAD_DOWN 0x04000000
#define N64_CTRLR_DPAD_LEFT 0x02000000
#define N64_CTRLR_DPAD_RIGHT 0x01000000

static int osd_active = 0;
#if 0
#include <zephyr/fs/fs.h>

static void action_fs_browse(struct MenuItem *item, void *opaque) {
  struct MenuFileBrowserDesc *desc = (struct MenuFileBrowserDesc *)opaque;
  menu_action_jump_menu(item, fs_browse_menu);
  menu_item_clear(fs_browse_menu);

  struct fs_dir_t zdp;
  fs_dir_t_init(&zdp);
  if (0 == fs_opendir(&zdp, desc->basedir)) {
    struct fs_dirent entry;
    while (1) {
      if (fs_readdir(&zdp, &entry) != 0)
        break;
      if (entry.name[0] == 0)
        break;
      char *tmp = (char *)malloc(strlen(entry.name) + 1); // XXX: Memory leak
      strcpy(tmp, entry.name);
      MenuItem_t *fs_item = menu_item_create(fs_browse_menu, tmp);
      menu_item_set_action(fs_item, action_fs_browse_open_file, opaque);
    }
    fs_closedir(&zdp);
  }
}
#endif

static void ui_thread(void *p1, void *p2, void *p3) {

  JsonCore core;
  json_glaze_read_file("/SD:/core.json", core);

  using namespace m64;
  MenuSystem sys;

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
  main_menu.addItem<MenuItemAction>("Restart",
                                    [&](MenuItemAction &) { sys_reboot(SYS_REBOOT_COLD); });
  main_menu.addItem<MenuItemAction>("Power Off",
                                    [&](MenuItemAction &) { sys_reboot(SYS_REBOOT_COLD); });

  //
  // Populate Settings Menu
  //
  for (int port = 0; port < 4; port++) {
    sett_menu.addItem<MenuItemList>(
        "LED Color Controller Port #" + std::to_string(port),
        std::vector<std::string>{"off", "red", "green", "blue"}, [port](MenuItemList &item) {
          const uint32_t colors_rgb[] = {0x000000, 0xff0000, 0x00ff00, 0x0000ff};
          leds_set_ctrl(port, colors_rgb[item.optIndex()]);
        });
  }

  //
  // Populate Core Menu from JSON
  //
  for (const auto &it : core.menu) {
    // JsonMenuItemAction
    if (auto *jAction = std::get_if<JsonMenuItemAction>(&it)) {
      auto onAction = [jAction](MenuItemAction &) {
        fpga_bus_write32(jAction->address, jAction->value);
      };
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
        fpga_bus_write32(address, itemValues[item.optIndex()]);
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
          fpga_bus_write_file(address, path.c_str());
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

  int64_t next = k_uptime_get();
  uint32_t ctrlr_prev = 0;
  while (1) {
    next += 100;
    k_sleep(K_TIMEOUT_ABS_MS(next)); /* absolute deadline: no drift */
    /* do the poll here */
    uint32_t ctrlr_curr;
    (void)fpga_bus_read32(0x10000104, &ctrlr_curr);
    if (ctrlr_curr == 0xffffffff)
      continue; // No ctrlr connected

    // Handle auto-repeat for navigation keys
    static uint32_t navigation_keys_prev = 0;
    static uint64_t navigation_timeout;
    const uint32_t navigation_mask = 0x0f000000;
    uint32_t navigation_keys = ctrlr_curr & navigation_mask;
    uint64_t uptime = k_uptime_get();
    if (navigation_keys) {
      if (navigation_keys_prev != navigation_keys) {
        navigation_timeout = uptime + 600; // initial delay
      } else if (uptime >= navigation_timeout) {
        // Fake a pos-edge
        ctrlr_prev &= ~navigation_keys;
        navigation_timeout = uptime + 200; // repeat delay
      }
    }
    navigation_keys_prev = navigation_keys;

    uint32_t ctrlr_down_edge = ~ctrlr_prev & ctrlr_curr;

    if (ctrlr_down_edge & N64_CTRLR_START) {
      osd_active = !osd_active;
      osd_enable(osd_active);
    }

    if (osd_active) {
      if (ctrlr_down_edge & N64_CTRLR_DPAD_UP) {
        sys.up();
      }
      if (ctrlr_down_edge & N64_CTRLR_DPAD_DOWN) {
        sys.down();
      }
      if (ctrlr_down_edge & N64_CTRLR_A) {
        sys.select();
      }
      if (ctrlr_down_edge & N64_CTRLR_B) {
        sys.back();
      }

      sys.draw();
    }

    ctrlr_prev = ctrlr_curr;
  }
}

extern "C" {
/* const has internal linkage in C++; force external linkage for main.c. */
extern const k_tid_t ui_tid;
K_THREAD_DEFINE(ui_tid, UI_STACK_SIZE, ui_thread, NULL, NULL, NULL, UI_PRIO, 0, K_TICKS_FOREVER);
}
