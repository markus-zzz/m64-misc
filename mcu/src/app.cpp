extern "C" {
#include "fpga_prg.h"
#include "fpga_spi.h"
#include "leds.h"
#include "osd.h"
#include <stdlib.h>
#include <string.h>
#ifdef __ZEPHYR__
#include <zephyr/fs/fs.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/reboot.h>
#else
#include "osd_host.h"
#include <ncurses.h>
#endif
}

#include <filesystem>

#include "json_glaze.h"
#include "ui.h"

using namespace UI;

class InfoScreen : public Screen {
public:
  InfoScreen(Screen *parent, std::string title, const JsonCore &core)
      : Screen(parent, std::move(title)) {
    meta_ = core.meta;
  }
  virtual void draw() const override {
    Screen::draw();
    unsigned col = 1;
    unsigned row = cBannerRows + 1;
    osd_printf(col, row++, "Name: %s", meta_.name.c_str());
    osd_printf(col, row++, "Description: %s", meta_.description.c_str());
    osd_printf(col, row++, "Author: %s", meta_.author.c_str());
    osd_printf(col, row++, "URL: %s", meta_.url.c_str());
    row++;
    uint32_t gitsha = 0;
    fpga_bus_read32(0x1000000c, &gitsha);
    osd_printf(col, row++, "Git SHA (fpga): %07x%s", gitsha & 0xfffffff,
               (1 << 31) & gitsha ? "-dirty" : "");
  }

private:
  decltype(JsonCore::meta) meta_;
};

#ifdef __ZEPHYR__
static std::string root_dir("/SD:/");
#else
static std::string root_dir("../../fpga/");
#endif

static int osd_active = 0;

static UserInterface sys;

static void loadCore(Menu &core_menu, const std::string &core_name) {
  const std::string &core_dir = root_dir + "/cores/" + core_name;
  //
  // Load bitstream into FPGA
  //
  /* Configure FPGA */
  (void)fpga_program_path((core_dir + "/fpga.bin").c_str());

  /* Load RISC-V firmware and boot */
  (void)fpga_bus_write32(0x10000000, 1); // Assert RISC-V reset
  (void)fpga_bus_write_file(0x10010000, (root_dir + "/system/bios.bin").c_str());
  (void)fpga_bus_write32(0x10000000, 0); // Deassert RISC-V reset

  /* Load OSD font */
  (void)fpga_bus_write_file(0x10030000, (root_dir + "/system/font16x16.bin").c_str());

  //
  // Parse JSON
  //
  JsonCore core;
  json_glaze_read_file(core_dir + "/core.json", core);

  //
  // Populate Core Menu from JSON
  //
  core_menu.clearItems();
  InfoScreen &info = sys.create<InfoScreen>(&core_menu, "Core Info", core);
  core_menu.addItem<MenuItemAction>("Info", [&](MenuItemAction &) { sys.jumpTo(info); });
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
      auto onOpen = [&core_menu, address = jBrowser->address](const std::string &path) {
        fpga_bus_write_file(address, path.c_str());
        sys.jumpTo(core_menu);
      };
      FileBrowser &browser =
          sys.create<FileBrowser>(&core_menu, jBrowser->label + " - Browser", root_dir + jBrowser->basedir,
                                  jBrowser->extensions, onOpen);

      auto onAction = [&browser](MenuItemAction &) { sys.jumpTo(browser); };
      core_menu.addItem<MenuItemAction>(jBrowser->label, onAction);
    }
  }
  core_menu.addItem<MenuItemAction>("Reset Core",
                                    [&](MenuItemAction &) { /* Reset the current core */ });
}

#define APP_STACK_SIZE 8192
#define APP_PRIO 5

#define N64_CTRLR_START 0x10000000
#define N64_CTRLR_A 0x80000000
#define N64_CTRLR_B 0x40000000
#define N64_CTRLR_DPAD_UP 0x08000000
#define N64_CTRLR_DPAD_DOWN 0x04000000
#define N64_CTRLR_DPAD_LEFT 0x02000000
#define N64_CTRLR_DPAD_RIGHT 0x01000000

void app_thread(void *p1, void *p2, void *p3) {
  (void)p1;
  (void)p2;
  (void)p3;

  std::vector<std::string> cores_installed;

  //
  // Find Installed Cores
  //
  std::string cores_dir(root_dir + "cores/");
#ifdef __ZEPHYR__
  struct fs_dir_t zdp;
  fs_dir_t_init(&zdp);
  if (0 == fs_opendir(&zdp, cores_dir.c_str())) {
    struct fs_dirent entry;
    while (1) {
      if (fs_readdir(&zdp, &entry) != 0)
        break;
      if (entry.name[0] == 0)
        break;
      if (entry.type != FS_DIR_ENTRY_DIR)
        continue;
      std::string core_name(entry.name);
      std::string core_dir = cores_dir + core_name;

      JsonCore core_json;
      if (json_glaze_read_file(core_dir + "/core.json", core_json) != 0)
        continue;

      cores_installed.push_back(core_json.meta.name);
    }
    fs_closedir(&zdp);
  }
#else
  std::error_code ec;
  for (std::filesystem::directory_iterator it(cores_dir, ec), end; !ec && it != end;
       it.increment(ec)) {
    if (it->is_directory()) {
      std::string core_name(it->path().filename().string());
      std::string core_dir = cores_dir + core_name;

      JsonCore core_json;
      if (json_glaze_read_file(core_dir + "/core.json", core_json) != 0)
        continue;

      cores_installed.push_back(core_json.meta.name);
    }
  }
#endif

  Menu &main_menu = sys.create<Menu>(nullptr, "Main Menu");
  Menu &load_menu = sys.create<Menu>(&main_menu, "Core Browser");
  Menu &core_menu = sys.create<Menu>(&main_menu, "Core Menu");
  Menu &sett_menu = sys.create<Menu>(&main_menu, "Settings Menu");
  Menu &tool_menu = sys.create<Menu>(&main_menu, "Tools Menu");

  //
  // Populate Main Menu
  //
  main_menu.addItem<MenuItemAction>("Load Core", [&](MenuItemAction &) { sys.jumpTo(load_menu); });
  main_menu.addItem<MenuItemAction>("Core Control",
                                    [&](MenuItemAction &) { sys.jumpTo(core_menu); });
  main_menu.addItem<MenuItemAction>("Settings", [&](MenuItemAction &) { sys.jumpTo(sett_menu); });
  main_menu.addItem<MenuItemAction>("Tools", [&](MenuItemAction &) { sys.jumpTo(tool_menu); });
  main_menu.addItem<MenuItemAction>("Restart", [&](MenuItemAction &) {
#ifdef __ZEPHYR__
    sys_reboot(SYS_REBOOT_COLD);
#endif
  });

  main_menu.addItem<MenuItemAction>("Power Off", [&](MenuItemAction &) {
#ifdef __ZEPHYR__
    sys_reboot(SYS_REBOOT_COLD);
#endif
  });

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
  // Populate Load Core Menu
  //
  for (auto &core : cores_installed) {
    load_menu.addItem<MenuItemAction>(
        core, [core_name = core, &main_menu, &core_menu](MenuItemAction &item) {
          (void)item;
          loadCore(core_menu, core_name);
          sys.jumpTo(main_menu);
          osd_active = false;
        });
  }

  //
  // Load first installed Core
  //
  loadCore(core_menu, "static");

#ifdef __ZEPHYR__
  //
  // Run UI Main Loop
  //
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
        navigation_timeout = uptime + 400; // initial delay
      } else if (uptime >= navigation_timeout) {
        // Fake a pos-edge
        ctrlr_prev &= ~navigation_keys;
        navigation_timeout = uptime + 100; // repeat delay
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
#else
  bool quit = false;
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
#endif
}

#ifdef __ZEPHYR__
extern "C" {
/* const has internal linkage in C++; force external linkage for main.c. */
extern const k_tid_t app_tid;
K_THREAD_DEFINE(app_tid, APP_STACK_SIZE, app_thread, NULL, NULL, NULL, APP_PRIO, 0,
                K_TICKS_FOREVER);
}
#endif
