#pragma once

#include <array>
#include <cstdint>
#include <glaze/core/meta.hpp>
#include <string>
#include <string_view>
#include <variant>
#include <vector>

struct JsonData {
  uint16_t id{};
  uint32_t address{};
  uint32_t maxsize{};
  std::string path{};
};

struct JsonMenuItemAction {
  std::string label;
  uint32_t address{};
  uint32_t value{};
};
struct JsonMenuItemListItem {
  std::string label;
  uint32_t value{};
};
struct JsonMenuItemList {
  std::string label;
  uint32_t address{};
  std::vector<JsonMenuItemListItem> items;
};
struct JsonMenuItemBrowser {
  std::string label;
  uint32_t address{};
  uint32_t maxsize{};
  std::string basedir;
  std::vector<std::string> extensions;
};

using JsonMenuItem = std::variant<JsonMenuItemAction, JsonMenuItemList, JsonMenuItemBrowser>;

// Each element is an object whose first key is "type" naming the alternative.
template <> struct glz::meta<JsonMenuItem> {
  static constexpr std::string_view tag = "type";
  static constexpr auto ids = std::array{"action", "list", "browser"};
};

struct JsonCore {
  struct {
    std::string name{};
    std::string description{};
    std::string author{};
    std::string url{};
    std::string version{};
  } meta;
  std::vector<JsonData> data;
  std::vector<JsonMenuItem> menu;
};

/* Stream-parse a JSON file with Glaze through a small fixed-size buffer
 * (the file is never fully loaded into RAM), log the result and return it in core.
 * Returns 0 on success, negative on error. */
int json_glaze_read_file(const std::string &path, JsonCore &core);
