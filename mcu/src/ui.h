#ifndef M64_UI_HPP__
#define M64_UI_HPP__

#include <cstddef>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

extern "C" {
#include "osd.h"
}

namespace UI {

class Menu;

class Screen {
public:
  Screen(Screen *parent, std::string title) : parent_(parent), title_(std::move(title)) {}
  virtual ~Screen() = default;

  Screen *parent() const { return parent_; }
  const std::string &title() const { return title_; }

  virtual void up() {}
  virtual void down() {}
  virtual void select() {}
  virtual bool back() { return false; } // return true if back is handled internally

  virtual void prologue() {}
  virtual void epilogue() {}

  // Default renders banner + items through the OSD; subclasses may override.
  virtual void draw() const;

  static constexpr unsigned cBannerRows = 3;
  static constexpr unsigned cVisibleRows = OSD_HEIGHT - (cBannerRows + 1);

private:
  Screen *parent_;
  std::string title_;
};

// Abstract base for everything shown in a Menu.
class MenuItem {
public:
  explicit MenuItem(std::string str) : str_(std::move(str)) {}
  virtual ~MenuItem() = default;

  const std::string &str() const { return str_; }

  // Text rendered for this item.
  virtual std::string text() const { return str_; }
  virtual void select() = 0;

private:
  std::string str_;
};

// Item that runs a callback when selected.
class MenuItemAction : public MenuItem {
public:
  using Action = std::function<void(MenuItemAction &)>;

  explicit MenuItemAction(std::string str, Action action = {})
      : MenuItem(std::move(str)), action_(std::move(action)) {}

  MenuItemAction &setAction(Action action) {
    action_ = std::move(action);
    return *this;
  }

  void select() override {
    if (action_)
      action_(*this);
  }

private:
  Action action_;
};

// Cycling option item; select advances to the next option, then runs the callback.
class MenuItemList : public MenuItem {
public:
  using Action = std::function<void(MenuItemList &)>;

  MenuItemList(std::string str, std::vector<std::string> opts, Action action = {})
      : MenuItem(std::move(str)), opts_(std::move(opts)), action_(std::move(action)) {}

  MenuItemList &setAction(Action action) {
    action_ = std::move(action);
    return *this;
  }

  const std::vector<std::string> &options() const { return opts_; }
  std::size_t optIndex() const { return optIdx_; }

  std::string text() const override;
  void select() override;

private:
  std::vector<std::string> opts_;
  Action action_;
  std::size_t optIdx_ = 0;
};

class Menu : public Screen {
public:
  Menu(Screen *parent, std::string title) : Screen(parent, std::move(title)) {}
  virtual ~Menu() = default;

  // Constructs an item of type T and appends it. T must be given explicitly.
  template <typename T, typename... Args> T &addItem(Args &&...args) {
    static_assert(std::is_base_of_v<MenuItem, T>, "T must derive from MenuItem");
    auto item = std::make_unique<T>(std::forward<Args>(args)...);
    T &ref = *item;
    items_.push_back(std::move(item));
    return ref;
  }
  void clearItems();

  const MenuItem *currentItem() const;
  MenuItem *currentItem();
  const std::vector<std::unique_ptr<MenuItem>> &items() const { return items_; }

  void up();
  void down();
  void select();

  // Default renders banner + items through the OSD; subclasses may override.
  virtual void draw() const;

private:
  std::vector<std::unique_ptr<MenuItem>> items_;
  std::size_t curr_ = 0;
};

// Lists the entries of a directory; selecting one calls the open callback with its path.
// Counterpart of action_fs_browse in src/osd.c.
class FileBrowser : public Screen {
public:
  using OpenFn = std::function<void(const std::string &path)>;

  FileBrowser(Screen *parent, std::string title, const std::string &basedir,
              const std::vector<std::string> &extensions, OpenFn onOpen)
      : Screen(parent, std::move(title)), basedir_(basedir), extensions_(extensions),
        onOpen_(onOpen) {}

  void up() override;
  void down() override;
  void select() override;
  bool back() override;

  void draw() const override;

  void prologue() override;
  void epilogue() override;

private:
  void browse();

  std::filesystem::path basedir_;
  std::vector<std::string> extensions_;
  std::filesystem::path currdir_;
  OpenFn onOpen_;

  std::vector<std::string> dir_entries_;
  std::vector<std::string> file_entries_;
  unsigned curridx_; // Into combined {dir_entries_, file_entries_}
  unsigned offset_;  // ditto
};

// Owns all Screens and tracks which one is active.
class UserInterface {
public:
  template <typename T, typename... Args> T &create(Screen *parent, Args &&...args) {
    auto screen = std::make_unique<T>(parent, std::forward<Args>(args)...);
    T &ref = *screen;
    screens_.push_back(std::move(screen));
    if (!current_)
      current_ = &ref;
    return ref;
  }

  Screen *current() const { return current_; }
  void jumpTo(Screen &screen) {
    if (current_)
      current_->epilogue();
    current_ = &screen;
    current_->prologue();
  }

  void draw() const;
  void up() {
    if (current_)
      current_->up();
  }
  void down() {
    if (current_)
      current_->down();
  }
  void select() {
    if (current_)
      current_->select();
  }
  void back() {
    if (current_) {
      if (!current_->back()) {
        if (current_->parent()) {
          current_ = current_->parent();
        }
      }
    }
  }

private:
  std::vector<std::unique_ptr<Screen>> screens_;
  Screen *current_ = nullptr;
};

} // namespace UI

#endif
