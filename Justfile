debug_app_path := "build/debug/Nab.app"
release_app_path := "build/release/Nab.app"
script := "swift run --quiet --package-path scripts"

default: verify

run-debug: build-debug (quit "debug")
    open {{ debug_app_path }}

run-debug-attached: build-debug (quit "debug")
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

quit configuration="":
    {{ script }} quit-app {{ configuration }}

collect-diagnostics:
    {{ script }} collect-diagnostics

verify: lint test build-debug
    @echo "verify passed: lint, test, build-debug"

run: build-debug (quit "debug")
    open {{ debug_app_path }}

run-release: build-release (quit "release")
    open {{ release_app_path }}

install: setup-signing build-release
    {{ script }} install-app

setup-signing:
    {{ script }} setup-signing

icon:
    {{ script }} generate-app-icon

fmt:
    swift format --in-place --recursive Package.swift Sources/ Tests/ scripts/

lint:
    swift format lint --strict --recursive Package.swift Sources/ Tests/ scripts/

clean:
    for dir in build .build scripts/.build; do if test -d "$dir"; then trash "$dir"; fi; done
