#include "json_glaze.h"

#include <cerrno>
#include <charconv>
#include <cstdint>
#include <cstdio>
#include <glaze/glaze.hpp>
#include <istream>
#include <streambuf>
#include <string>
#include <vector>

#ifdef __ZEPHYR__
#include <zephyr/fs/fs.h>
#include <zephyr/logging/log.h>

LOG_MODULE_REGISTER(json_glaze, LOG_LEVEL_INF);
#else
/* Host build: plain stdio logging and std::ifstream. */
#include <fstream>
#define LOG_ERR(...) (std::fprintf(stderr, "ERR: " __VA_ARGS__), std::fputc('\n', stderr))
#define LOG_INF(...) (std::printf("INF: " __VA_ARGS__), std::putchar('\n'))
#endif

#ifdef __ZEPHYR__

/*
 * std::streambuf that reads from a Zephyr fs_file_t via fs_read().
 *
 * std::ifstream cannot be used here: libstdc++ reads files through picolibc
 * stdio (fopen/fread), but Zephyr's POSIX fdopen() returns a pointer to its
 * own fd-table entry cast to FILE*, which picolibc's fread() cannot read.
 */
class fs_streambuf : public std::streambuf {
public:
  explicit fs_streambuf(struct fs_file_t *file) : file_(file) {}

protected:
  int_type underflow() override {
    ssize_t n = fs_read(file_, buf_, sizeof(buf_));
    if (n <= 0) {
      return traits_type::eof();
    }
    setg(buf_, buf_, buf_ + n);
    return traits_type::to_int_type(buf_[0]);
  }

private:
  struct fs_file_t *file_;
  char buf_[256];
};

/* Standard std::istream over an open Zephyr file. */
class fs_istream : public std::istream {
public:
  explicit fs_istream(struct fs_file_t *file) : std::istream(nullptr), sb_(file) { rdbuf(&sb_); }

private:
  fs_streambuf sb_;
};

#endif // __ZEPHYR__

/* Size of the in-RAM window; Glaze refills it from the stream while parsing. */
constexpr size_t kWindow = 1024;

// Every uint32_t read from JSON accepts either a number (decimal) or a string
// holding hex digits with an optional "0x" prefix. No exceptions are used;
// failures are reported through ctx.error.
template <> struct glz::from<glz::JSON, uint32_t> {
  template <auto Opts>
  static void op(uint32_t &value, glz::is_context auto &&ctx, auto &&it, auto end) {
    if (glz::skip_ws<Opts>(ctx, it, end))
      return;
    if (it == end) {
      ctx.error = glz::error_code::unexpected_end;
      return;
    }
    if (*it == '"') {
      std::string s;
      glz::parse<glz::JSON>::op<Opts>(s, ctx, it, end);
      if (bool(ctx.error))
        return;
      std::string_view sv = s;
      if (sv.starts_with("0x") || sv.starts_with("0X"))
        sv.remove_prefix(2);
      // Allow '_' as a digit separator, but only between two digits.
      std::string digits;
      digits.reserve(sv.size());
      bool ok = !sv.empty();
      for (size_t i = 0; i < sv.size() && ok; ++i) {
        if (sv[i] == '_') {
          ok = i > 0 && i + 1 < sv.size() && sv[i - 1] != '_' && sv[i + 1] != '_';
        } else {
          digits.push_back(sv[i]);
        }
      }
      auto [ptr, ec] = std::from_chars(digits.data(), digits.data() + digits.size(), value, 16);
      if (!ok || ec != std::errc{} || ptr != digits.data() + digits.size()) {
        ctx.error = glz::error_code::parse_error;
        ctx.custom_error_message = "invalid hex value";
      }
    } else {
      uint64_t n{};
      glz::parse<glz::JSON>::op<Opts>(n, ctx, it, end);
      if (bool(ctx.error))
        return;
      if (n > std::numeric_limits<uint32_t>::max()) {
        ctx.error = glz::error_code::parse_number_failure;
        return;
      }
      value = static_cast<uint32_t>(n);
    }
  }
};

// Counterpart of the reader above: every uint32_t is written as a "0x..." hex string.
template <> struct glz::to<glz::JSON, uint32_t> {
  template <auto Opts>
  static void op(uint32_t value, glz::is_context auto &&ctx, auto &&b, auto &ix) {
    // Quote + "0x" + up to 8 digits + quote, plus room for a trailing comma.
    if (!glz::ensure_space(ctx, b, ix + 16)) [[unlikely]]
      return;
    b[ix++] = '"';
    b[ix++] = '0';
    b[ix++] = 'x';
    auto [end, ec] = std::to_chars(&b[ix], &b[ix] + 8, value, 16);
    ix += static_cast<size_t>(end - &b[ix]);
    b[ix++] = '"';
  }
};

namespace {

/* Parse any std::istream into core and log it. */
int parse_stream(std::istream &in, const char *path, JsonCore &core) {
  glz::basic_istream_buffer<std::istream, kWindow> buffer(in);

  core = JsonCore{};
  auto ec = glz::read<glz::opts{.error_on_unknown_keys = false}>(core, buffer);
  if (ec) {
    LOG_ERR("glaze: parse of %s failed (%d)", path, static_cast<int>(ec.ec));
    return -EINVAL;
  }

  for (const auto &d : core.data) {
    uint32_t addr = d.address;
    LOG_INF("glaze: id=%u addr=0x%x", static_cast<unsigned>(d.id), static_cast<unsigned>(addr));
  }

  std::string out;
  if (glz::write<glz::opts{.prettify = true}>(core, out)) {
    LOG_ERR("glaze: write of %s failed", path);
    return -EINVAL;
  }
  LOG_INF("glaze: %s:\n%s", path, out.c_str());
  return 0;
}

} // namespace

#ifdef __ZEPHYR__
int json_glaze_read_file(const char *path, JsonCore &core) {
  struct fs_file_t file;
  fs_file_t_init(&file);

  int rc = fs_open(&file, path, FS_O_READ);
  if (rc < 0) {
    LOG_ERR("glaze: open(%s) failed (%d)", path, rc);
    return rc;
  }

  int ret;
  {
    fs_istream in(&file);
    ret = parse_stream(in, path, core);
  }

  fs_close(&file);
  return ret;
}
#else
int json_glaze_read_file(const char *path, JsonCore &core) {
  std::ifstream in(path, std::ios::binary);
  if (!in) {
    LOG_ERR("glaze: open(%s) failed", path);
    return -ENOENT;
  }
  return parse_stream(in, path, core);
}
#endif
