CXX      ?= g++
TARGET   := libproled-corners.so
CXXFLAGS := -shared -fPIC -fno-gnu-unique -O2 -std=c++23 -Wall -Wextra -Wno-unused-parameter $(shell pkg-config --cflags hyprland)
LDFLAGS  := -lGLESv2

.PHONY: all clean

all: $(TARGET)

$(TARGET): main.cpp
	$(CXX) $(CXXFLAGS) $< -o $@ $(LDFLAGS)

clean:
	rm -f $(TARGET)
