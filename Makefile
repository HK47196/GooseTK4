GOOSE ?= $(if $(wildcard ../goose-v2026.6-linux-x64/goose),../goose-v2026.6-linux-x64/goose,goose)
BLP ?= blueprint-compiler
BUILD_DIR := build

HANDWRITTEN_GOOSE := \
	runtime.goose \
	input.goose \
	gtk4.goose \
	gtk4_wake/gtk4_wake.goose \
	tools/gtk_codegen.goose \
	test/test_codegen.goose \
	examples/showcase/app.goose \
	examples/editor/editor.goose \
	test/test_worker_wake.goose \
	test/test_runtime.goose \
	examples/composer/app.goose

ROOT_PROGRAMS := \
	tools/gtk_codegen.goose \
	test/test_codegen.goose \
	examples/showcase/app.goose \
	examples/editor/editor.goose \
	test/test_worker_wake.goose \
	test/test_runtime.goose \
	examples/composer/app.goose

.PHONY: test-runtime run-composer all codegen check format format-check test build run-showcase run-editor clean windows package-windows

all: check build

codegen:
	$(GOOSE) tools/gtk_codegen.goose -- api \
		--out-c src/gtk4_gen.c \
		--out-goose gen_widgets.goose
	$(BLP) compile examples/showcase/ui/app.blp --output examples/showcase/ui/app.ui
	$(BLP) compile examples/showcase/ui/task_row.blp --output examples/showcase/ui/task_row.ui
	$(BLP) compile examples/editor/ui/editor.blp --output examples/editor/ui/editor.ui
	$(GOOSE) tools/gtk_codegen.goose -- ui examples/showcase/ui/app.ui \
		--out examples/showcase/ui_gen.goose \
		--embed-path ui/app.ui \
		--namespace ui_gen \
		--struct-name AppUI \
		--enum-name Signal
	$(GOOSE) tools/gtk_codegen.goose -- ui examples/showcase/ui/task_row.ui \
		--out examples/showcase/task_row_gen.goose \
		--embed-path ui/task_row.ui \
		--namespace task_row_gen \
		--struct-name TaskRowUI \
		--enum-name TaskRowSignal
	$(GOOSE) tools/gtk_codegen.goose -- ui examples/editor/ui/editor.ui \
		--out examples/editor/editor_gen.goose \
		--embed-path ui/editor.ui \
		--namespace editor_gen \
		--struct-name EditorUI \
		--enum-name EditorSignal

check:
	@for prog in $(ROOT_PROGRAMS); do \
		echo "Checking $$prog"; \
		$(GOOSE) check --diagnostics json $$prog || exit 1; \
	done

format:
	$(GOOSE) format $(HANDWRITTEN_GOOSE)

format-check:
	$(GOOSE) format --check $(HANDWRITTEN_GOOSE) gen_widgets.goose

$(BUILD_DIR)/test_gtk: test/native/test_gtk.c test/native/goose.h $(wildcard src/*.c src/*.h)
	mkdir -p $(BUILD_DIR)
	$(CC) $(CFLAGS) -std=c99 -Itest/native $< -o $@ $(shell pkg-config --cflags --libs gtk4) $(LDFLAGS)

test: check format-check $(BUILD_DIR)/test_gtk
	./$(BUILD_DIR)/test_gtk queue
	GOOSE=$(GOOSE) $(GOOSE) test/test_codegen.goose

build:
	mkdir -p $(BUILD_DIR)
	$(GOOSE) build -o $(BUILD_DIR)/showcase examples/showcase/app.goose
	$(GOOSE) build -o $(BUILD_DIR)/editor examples/editor/editor.goose
	$(GOOSE) build -o $(BUILD_DIR)/test_worker_wake test/test_worker_wake.goose
	$(GOOSE) build -o $(BUILD_DIR)/test_runtime test/test_runtime.goose
	$(GOOSE) build -o $(BUILD_DIR)/composer examples/composer/app.goose

windows:
	python3 -B tools/windows/build.py "$(BUILD_DIR)"

package-windows: windows
	python3 -m zipfile -c "$(BUILD_DIR)/win64.zip.tmp" "$(BUILD_DIR)/win64"
	mv "$(BUILD_DIR)/win64.zip.tmp" "$(BUILD_DIR)/win64.zip"

test-runtime: build $(BUILD_DIR)/test_gtk
	./$(BUILD_DIR)/test_gtk
	$(GOOSE) test/test_runtime.goose
	./$(BUILD_DIR)/test_runtime
	./$(BUILD_DIR)/test_worker_wake

run-composer:
	$(GOOSE) examples/composer/app.goose

run-showcase:
	$(GOOSE) examples/showcase/app.goose

run-editor:
	$(GOOSE) examples/editor/editor.goose

clean:
	rm -rf $(BUILD_DIR)
