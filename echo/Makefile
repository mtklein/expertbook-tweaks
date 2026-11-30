CXXFLAGS ?= -O2 -Wall
LIB := ../hosts/expertbook/home/.local/lib/spa-0.2/aec/libspa-aec-longtail.so

$(LIB): aec-longtail.cpp
	mkdir -p $(dir $(LIB))
	$(CXX) $(CXXFLAGS) -std=c++17 -shared -fPIC -o $@ $< $(shell pkg-config --cflags --libs libspa-0.2 webrtc-audio-processing-1 speexdsp)

clean:
	rm -f $(LIB)
