#ifndef M64_MENU_HPP__
#define M64_MENU_HPP__

#include <cstddef>
#include <functional>
#include <memory>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

namespace m64 {

class Menu;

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

class Menu {
public:
  Menu(Menu *parent, std::string title) : parent_(parent), title_(std::move(title)) {}
  virtual ~Menu() = default;

  Menu *parent() const { return parent_; }
  const std::string &title() const { return title_; }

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
  Menu *parent_;
  std::string title_;
  std::vector<std::unique_ptr<MenuItem>> items_;
  std::size_t curr_ = 0;
};

// Lists the entries of a directory; selecting one calls the open callback with its path.
// Counterpart of action_fs_browse in src/osd.c.
class MenuFileBrowser : public Menu {
public:
  using OpenFn = std::function<void(const std::string &path)>;

  MenuFileBrowser(Menu *parent, std::string title) : Menu(parent, std::move(title)) {}

  // Repopulates the menu from basedir. Call before making this menu current.
  // If extensions is non-empty, only entries with one of those extensions are listed
  // (compared case-insensitively, leading dot optional: "bin" or ".bin"). Empty lists all.
  void browse(const std::string &basedir, const std::vector<std::string> &extensions,
              OpenFn onOpen);
};

// Owns all menus and tracks which one is active.
class MenuSystem {
public:
  // The first menu created becomes the root and the initial current menu.
  template <typename T = Menu, typename... Args> T &create(Menu *parent, Args &&...args) {
    auto menu = std::make_unique<T>(parent, std::forward<Args>(args)...);
    T &ref = *menu;
    menus_.push_back(std::move(menu));
    if (!current_)
      current_ = &ref;
    return ref;
  }

  Menu *current() const { return current_; }
  void jumpTo(Menu &menu) { current_ = &menu; }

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
    if (current_ && current_->parent())
      current_ = current_->parent();
  }

private:
  std::vector<std::unique_ptr<Menu>> menus_;
  Menu *current_ = nullptr;
};

} // namespace m64

#endif
