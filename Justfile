debug_app_path := "build/debug/Nab.app"
release_app_path := "build/release/Nab.app"
script := "swift run --quiet --package-path scripts"

default: verify

run-debug: build-debug quit
    open {{ debug_app_path }}

run-debug-attached: build-debug quit
    "{{ debug_app_path }}/Contents/MacOS/Nab"

build-debug:
    {{ script }} bundle-app debug

build-release:
    {{ script }} bundle-app release

test:
    {{ script }} run-tests

test-tsan:
    swift test --sanitize=thread

test-asan:
    swift test --sanitize=address

quit:
    {{ script }} quit-app

collect-diagnostics:
    {{ script }} collect-diagnostics

verify: lint test build-debug
    @echo "verify passed: lint, test, build-debug"

run: build-debug quit
    open {{ debug_app_path }}

run-release: build-release quit
    open {{ release_app_path }}

install: build-release
    {{ script }} install-app

icon:
    {{ script }} generate-app-icon

fmt:
    swift format --in-place --recursive Package.swift Sources/ Tests/ scripts/

lint:
    swift format lint --strict --recursive Package.swift Sources/ Tests/ scripts/

clean:
    swift package clean
    swift package --package-path scripts clean
    if test -d build; then trash build; fi
