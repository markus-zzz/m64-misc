# SPDX-License-Identifier: Apache-2.0

# Application entry point
cmake_minimum_required(VERSION 3.20.0)

# Point Zephyr at this repo's out-of-tree board directory.
set(BOARD_ROOT ${CMAKE_CURRENT_SOURCE_DIR})

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(m64_app)

target_sources(app PRIVATE src/usb.c src/main.c src/leds.c src/fpga_prg.c src/fpga_spi.c src/osd.c src/menu.cpp src/ui.cpp src/json_glaze.cpp)

# Glaze (header-only C++23 JSON), fetched by west into modules/lib/glaze.
target_include_directories(app PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../modules/lib/glaze/include)
target_compile_options(app PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions>)
