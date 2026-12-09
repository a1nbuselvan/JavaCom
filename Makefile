.PHONY: test build release app dmg verify clean

TMPDIR ?= /tmp
CLANG_MODULE_CACHE_PATH ?= /tmp/clang-cache
SWIFT_ENV = TMPDIR="$(TMPDIR)" CLANG_MODULE_CACHE_PATH="$(CLANG_MODULE_CACHE_PATH)"

test:
	$(SWIFT_ENV) swift test --disable-sandbox

build:
	$(SWIFT_ENV) swift build --disable-sandbox

release:
	$(SWIFT_ENV) swift build -c release --disable-sandbox

app:
	./scripts/build-app.sh --app-only

dmg:
	./scripts/build-app.sh

verify:
	codesign --verify --deep --strict --verbose=2 dist/JavaCom.app

clean:
	rm -rf .build dist/JavaCom.app dist/JavaCom.dmg
