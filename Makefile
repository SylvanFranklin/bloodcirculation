BLOOD ?= blood
export MACOSX_DEPLOYMENT_TARGET := 14.0
BUILD = build
CLI = $(BUILD)/bloodcirculation
APP = $(CLI).app
NATIVE = $(BUILD)/libCirculation.dylib
BLOOD_SRC = main.blood package.blood package.lock $(wildcard */*.blood) $(wildcard platform/*.c) platform/driver.h
BRIDGE_SRC = $(wildcard native/*.m)
OBJS = $(patsubst native/%.m,$(BUILD)/objects/%.o,$(BRIDGE_SRC))
FLAGS = -O3 -fobjc-arc -fblocks -fvisibility=hidden -mmacosx-version-min=$(MACOSX_DEPLOYMENT_TARGET) \
        -Wall -Wextra -Werror -Wno-deprecated-declarations
LIBS = -framework Carbon -framework AppKit -framework ApplicationServices -framework ServiceManagement -framework IOKit

.PHONY: all app release native check test smoke compat scenes clean archive install package-test guide
all: app
app: release
	@bash packaging/package.sh
	@echo "Built $(APP)"
release: $(CLI) $(NATIVE)
native: $(NATIVE)

$(CLI): $(BLOOD_SRC) Makefile
	@mkdir -p $(BUILD)
	$(BLOOD) build --release -o $(CLI)
	@nm -gm $(CLI) | grep -q ') external _bc_worker$$' || (echo 'Missing worker export' >&2; exit 1)

$(BUILD)/objects/%.o: native/%.m $(wildcard native/*.h) platform/driver.h Makefile
	@mkdir -p $(BUILD)/objects
	@clang $(FLAGS) -c $< -o $@

$(NATIVE): $(OBJS)
	@clang -dynamiclib $(FLAGS) -Wl,-install_name,@rpath/libCirculation.dylib -o $@ $(OBJS) $(LIBS)

check:
	$(BLOOD) check
	$(BLOOD) lint

smoke: app key-test trackpad-test
	python3 tools/actions.py
	python3 tools/helpers_test.py
	python3 tools/switch_wm_test.py
	python3 tools/agent_test.py
	python3 tools/agent_test.py --appkit --bundle
	python3 tools/scenes.py

test: smoke
	$(BLOOD) test

compat: release
	python3 tools/actions.py --extended
	python3 tools/config_compat.py
	python3 tools/replays.py --seeds 100

scenes: app
	python3 tools/scenes.py --output build/scenes

install: app
	python3 packaging/install.py

package-test: archive
	python3 tools/package_test.py

guide: README.typ
	@mkdir -p $(BUILD)
	typst compile README.typ $(BUILD)/README.pdf

archive: app
	ditto -c -k --keepParent --sequesterRsrc $(APP) $(BUILD)/bloodcirculation.zip

clean:
	rm -rf $(BUILD)/objects $(CLI) $(NATIVE) $(APP) $(BUILD)/bloodcirculation.zip $(BUILD)/README.pdf $(BUILD)/scenes $(BUILD)/trackpad $(BUILD)/keys $(BUILD)/survey $(BUILD)/frames

.PHONY: frame-test
frame-test: $(NATIVE)
	clang $(FLAGS) tools/frames.m -Lbuild -lCirculation -Wl,-rpath,@loader_path $(LIBS) -o build/frames
	build/frames

.PHONY: survey-test
survey-test: $(NATIVE)
	clang $(FLAGS) tools/survey.m -Lbuild -lCirculation -Wl,-rpath,@loader_path $(LIBS) -o build/survey
	build/survey

.PHONY: key-test
key-test:
	@mkdir -p $(BUILD)
	clang $(FLAGS) tools/keys.m -Wl,-dead_strip $(LIBS) -o build/keys
	build/keys

.PHONY: trackpad-test
trackpad-test: $(BUILD)/objects/Trackpad.o
	@clang $(FLAGS) tools/trackpad.m $< -o build/trackpad
	@build/trackpad
