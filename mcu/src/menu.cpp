#include "menu.h"

extern "C" {
#include "osd.h"
#ifdef __ZEPHYR__
#include <zephyr/fs/fs.h>
#endif
}

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <filesystem>

namespace m64 {

std::string MenuItemList::text() const {
  if (opts_.empty())
    return str();
  char buf[96];
  std::snprintf(buf, sizeof(buf), "%-30s <%s>", str().c_str(), opts_[optIdx_].c_str());
  return buf;
}

void MenuItemList::select() {
  if (!opts_.empty())
    optIdx_ = (optIdx_ + 1) % opts_.size();
  if (action_)
    action_(*this);
}

void Menu::clearItems() {
  items_.clear();
  curr_ = 0;
}

const MenuItem *Menu::currentItem() const {
  return curr_ < items_.size() ? items_[curr_].get() : nullptr;
}
MenuItem *Menu::currentItem() { return curr_ < items_.size() ? items_[curr_].get() : nullptr; }

void Menu::up() {
  if (curr_ > 0)
    curr_--;
}

void Menu::down() {
  if (curr_ + 1 < items_.size())
    curr_++;
}

void Menu::select() {
  if (MenuItem *item = currentItem())
    item->select();
}

void Menu::draw() const {
  osd_clear();
  // Banner
  osd_printf(0, 1, " %s", title_.c_str());
  for (unsigned i = 0; i < 3; i++)
    osd_invert(0, i, OSD_WIDTH);
  // Items
  unsigned row = 4;
  for (std::size_t i = 0; i < items_.size(); i++, row++) {
    osd_printf(0, row, "%s", items_[i]->text().c_str());
    if (i == curr_)
      osd_invert(0, row, OSD_WIDTH);
  }
  osd_flush();
}

static std::string normExt(std::string ext) {
  if (!ext.empty() && ext[0] == '.')
    ext.erase(0, 1);
  std::transform(ext.begin(), ext.end(), ext.begin(),
                 [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
  return ext;
}

void MenuFileBrowser::browse(const std::string &basedir, const std::vector<std::string> &extensions,
                             OpenFn onOpen) {
  clearItems();
  std::vector<std::string> exts;
  for (const auto &e : extensions)
    exts.push_back(normExt(e));
  std::error_code ec;
  std::vector<std::string> names;
#ifdef __ZEPHYR__
  struct fs_dir_t zdp;
  fs_dir_t_init(&zdp);
  if (0 == fs_opendir(&zdp, basedir.c_str())) {
    struct fs_dirent entry;
    while (1) {
      if (fs_readdir(&zdp, &entry) != 0)
        break;
      if (entry.name[0] == 0)
        break;
      // XXX: also filter on extension
      names.push_back(std::string(entry.name));
    }
    fs_closedir(&zdp);
  }
#else
  for (std::filesystem::directory_iterator it(basedir, ec), end; !ec && it != end; it.increment(ec))
    if (exts.empty() ||
        std::find(exts.begin(), exts.end(), normExt(it->path().extension().string())) != exts.end())
      names.push_back(it->path().filename().string());
#endif
  std::sort(names.begin(), names.end());
  for (const auto &name : names) {
    std::string path = (std::filesystem::path(basedir) / name).string();
    addItem<MenuItemAction>(name, [path, onOpen](MenuItemAction &) { onOpen(path); });
  }
}

void MenuSystem::draw() const {
  if (current_)
    current_->draw();
}

} // namespace m64
