#include "ui.h"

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

namespace UI {

void Screen::draw() const {
  // Draw Screen Banner
  osd_printf(0, 1, " %s", title().c_str());
  for (unsigned i = 0; i < cBannerRows; i++)
    osd_invert(0, i, OSD_WIDTH);
}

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
  Screen::draw();
  // Items
  unsigned row = cBannerRows + 1;
  for (std::size_t i = 0; i < items_.size(); i++, row++) {
    osd_printf(0, row, "%s", items_[i]->text().c_str());
    if (i == curr_)
      osd_invert(0, row, OSD_WIDTH);
  }
}

static std::string normExt(std::string ext) {
  if (!ext.empty() && ext[0] == '.')
    ext.erase(0, 1);
  std::transform(ext.begin(), ext.end(), ext.begin(),
                 [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
  return ext;
}

void FileBrowser::browse() {
  std::vector<std::string> exts;
  for (const auto &e : extensions_)
    exts.push_back(normExt(e));
  std::error_code ec;

  curridx_ = 0;
  offset_ = 0;
  dir_entries_.clear();
  file_entries_.clear();
#ifdef __ZEPHYR__
  struct fs_dir_t zdp;
  fs_dir_t_init(&zdp);
  if (0 == fs_opendir(&zdp, currdir_.c_str())) {
    struct fs_dirent entry;
    while (1) {
      if (fs_readdir(&zdp, &entry) != 0)
        break;
      if (entry.name[0] == 0)
        break;
      if (entry.type == FS_DIR_ENTRY_DIR) {
        dir_entries_.push_back(std::string(entry.name));
      } else {
        // XXX: also filter on extension
        file_entries_.push_back(std::string(entry.name));
      }
    }
    fs_closedir(&zdp);
  }
#else
  for (std::filesystem::directory_iterator it(currdir_, ec), end; !ec && it != end;
       it.increment(ec)) {
    if (it->is_directory()) {
      dir_entries_.push_back(it->path().filename().string());
    } else if (it->is_regular_file()) {
      if (exts.empty() || std::find(exts.begin(), exts.end(),
                                    normExt(it->path().extension().string())) != exts.end())
        file_entries_.push_back(it->path().filename().string());
    }
  }
#endif
  std::sort(dir_entries_.begin(), dir_entries_.end());
  std::sort(file_entries_.begin(), file_entries_.end());
}

void FileBrowser::prologue() {
  currdir_ = basedir_;
  browse();
}

void FileBrowser::epilogue() {
  // Deallocate the loaded directory
  dir_entries_.clear();
  file_entries_.clear();
}

void FileBrowser::draw() const {
  Screen::draw();
  // Items
  unsigned row = cBannerRows + 1;

  unsigned idx = offset_;
  while (row < cBannerRows + 1 + cVisibleRows) {
    if (idx < dir_entries_.size()) {
      osd_printf(0, row, "%-56s <DIR>", dir_entries_[idx].c_str());
    } else if (idx < dir_entries_.size() + file_entries_.size()) {
      osd_printf(0, row, "%s", file_entries_[idx - dir_entries_.size()].c_str());
    }

    if (idx == curridx_) {
      osd_invert(0, row, OSD_WIDTH);
    }
    idx++;
    row++;
  }
}

void FileBrowser::up() {
  if (curridx_ > 0) {
    curridx_--;
    if (curridx_ < offset_) {
      offset_--;
    }
  }
}
void FileBrowser::down() {
  if (curridx_ + 1 < dir_entries_.size() + file_entries_.size()) {
    curridx_++;
    if (curridx_ >= offset_ + cVisibleRows) {
      offset_++;
    }
  }
}

void FileBrowser::select() {
  if (curridx_ < dir_entries_.size()) {
    auto &dir = dir_entries_[curridx_];
    currdir_ = (std::filesystem::path(currdir_) / dir).string();
    browse();
  } else {
    auto &file = file_entries_[curridx_ - dir_entries_.size()];
    std::string path = (std::filesystem::path(currdir_) / file).string();
    onOpen_(path);
  }
}

bool FileBrowser::back() {
  if (currdir_ != basedir_) {
    currdir_ = (currdir_ / "..").lexically_normal();
    browse();
    return true;
  }
  return false;
}

void UserInterface::draw() const {
  osd_clear();
  if (current_)
    current_->draw();
  osd_flush();
}

} // namespace UI
