GOOSE ?= $(if $(wildcard ../goose-v2026.6-linux-x64/goose),../goose-v2026.6-linux-x64/goose,goose)
BLP ?= blueprint-compiler
BUILD_DIR := build

HANDWRITTEN_GOOSE := \
	gtk4.goose \
	gtk4_wake/gtk4_wake.goose \
	tools/gtk_codegen.goose \
	test/test_codegen.goose \
	examples/showcase/app.goose \
	examples/editor/editor.goose \
	test/test_worker_wake.goose

ROOT_PROGRAMS := \
	tools/gtk_codegen.goose \
	test/test_codegen.goose \
	examples/showcase/app.goose \
	examples/editor/editor.goose \
	test/test_worker_wake.goose

.PHONY: all codegen check format format-check test build run-showcase run-editor clean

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

test: check format-check
	GOOSE=$(GOOSE) $(GOOSE) test/test_codegen.goose

build:
	mkdir -p $(BUILD_DIR)
	$(GOOSE) build -o $(BUILD_DIR)/showcase examples/showcase/app.goose
	$(GOOSE) build -o $(BUILD_DIR)/editor examples/editor/editor.goose
	$(GOOSE) build -o $(BUILD_DIR)/test_worker_wake test/test_worker_wake.goose

run-showcase:
	$(GOOSE) examples/showcase/app.goose

run-editor:
	$(GOOSE) examples/editor/editor.goose

clean:
	rm -rf $(BUILD_DIR)
