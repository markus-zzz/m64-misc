# Host (non-Zephyr) builds.
#   cmake -S host -B build-host && cmake --build build-host
#   ./build-host/menu_cpp_host [file.json]   menu demo; parses file.json first if given
cmake_minimum_required(VERSION 3.20)
project(m64_host C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Curses REQUIRED)

# C++ menu (host/menu.cpp) on an ncurses mock of osd.h, plus the Glaze JSON parser.
add_executable(menu_cpp_host menu_cpp_main.cpp ../src/app.cpp ../src/ui.cpp osd_ncurses.c ../src/json_glaze.cpp)
target_include_directories(menu_cpp_host PRIVATE ../src . ${CURSES_INCLUDE_DIRS}
                           ${CMAKE_CURRENT_SOURCE_DIR}/../../modules/lib/glaze/include)
target_link_libraries(menu_cpp_host PRIVATE ${CURSES_LIBRARIES})
target_compile_options(menu_cpp_host PRIVATE -Wall -Wextra)
