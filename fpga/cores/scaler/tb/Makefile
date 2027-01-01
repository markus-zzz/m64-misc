# Verilator bench for core_top. Usage: make run   (writes out_0.png .. out_4.png)
ROOT := ../../..
SRCS := ../core_top.sv ../video_scaler.sv $(ROOT)/utils.sv $(ROOT)/dpram.sv

all: run

obj_dir/Vcore_top: $(SRCS) tb_main.cpp
	verilator --cc --exe --build -Wno-fatal -Wno-lint -Wno-style --top-module core_top \
	  -CFLAGS "$$(pkg-config --cflags libpng 2>/dev/null)" \
	  -LDFLAGS "$$(pkg-config --libs libpng 2>/dev/null || echo -lpng)" \
	  $(SRCS) tb_main.cpp

run: obj_dir/Vcore_top
	./obj_dir/Vcore_top

clean:
	rm -rf obj_dir out_*.png
