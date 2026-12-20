NVIM = nvim
PANVIMDOC ?= .test/panvimdoc/panvimdoc.sh

FILES := $(wildcard tests/*_spec.lua)
TEST_PLUGINS ?= all
.NOTPARALLEL:

.PHONY: test tests $(FILES) plenary-tests mini-tests test-plugins lazy clean readme docs

# The suites share .test data. Run them serially from the repository root.
test tests: plenary-tests mini-tests

# Plenary starts a fresh editor for each spec file.
plenary-tests: test-plugins
	$(NVIM) --clean --headless -u scripts/minimal_init.lua +"PlenaryBustedDirectory tests {minimal_init = 'scripts/minimal_init.lua', sequential=true}"

# For example, make tests/delete_failure_spec.lua
$(FILES): test-plugins
	$(NVIM) --clean --headless -u scripts/minimal_init.lua +"PlenaryBustedFile $@ {minimal_init = 'scripts/minimal_init.lua'}"

# mini.test drives the picker UIs in child editors.
mini-tests: test-plugins
	$(NVIM) --headless --noplugin -u scripts/minimal_init_mini.lua -c "lua MiniTest.run()"

# Retain the old make target for existing contributor scripts.
lazy: test-plugins

test-plugins:
	bash scripts/test-plugins.sh "$(TEST_PLUGINS)"

readme:
	$(NVIM) --clean --headless -l scripts/update_readme.lua

# Keep panvimdoc options in sync with .github/workflows/docgen.yml.
docs: readme
	@test -f "$(PANVIMDOC)" || { echo "Missing panvimdoc.sh. See CONTRIBUTING.md or set PANVIMDOC=/path/to/panvimdoc.sh"; exit 1; }
	@mkdir -p .test doc
	bash "$(PANVIMDOC)" --project-name auto-session --input-file README.md \
		--vim-version 'Neovim 0.12+' --no-date true --demojify true \
		--treesitter true --shift-heading-level-by -1
	sed 's/[[:space:]]*$$//' doc/auto-session.txt > .test/auto-session.txt
	mv .test/auto-session.txt doc/auto-session.txt
	$(NVIM) --clean --headless -c "helptags doc" -c "qa!"

clean:
	rm -rf .test
