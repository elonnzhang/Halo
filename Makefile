# Halo — build harness
#
# Targets:
#   make build       Compile in debug
#   make test        Run unit tests
#   make check       Run 13 repo invariants (l10n parity/orphans/missing keys,
#                    HaloCore/AX/privacy/onChange/macOS-14+ symbol guards,
#                    deployment & version parity, Markdown links, git diff,
#                    script syntax & parse_perf_log.py --self-test)
#                    via scripts/check-invariants.sh
#   make icon        Rebuild Halo.icns from CoreGraphics renderer
#   make app         Produce dist/Halo.app (release, ad-hoc OR Developer ID)
#   make install     Copy Halo.app into /Applications
#   make run         Launch the assembled bundle
#   make smoke       Golden-path UI smoke test of dist/Halo.app on a throwaway
#                    copy using a temporary virtual display + virtual pointer
#                    (does not touch your mouse; no permissions needed)
#   make bench       HALO_PERF_LOG=1 perf benchmark via scripts/bench-perf.sh
#                    (drives scripts/smoke.sh; needs dist/Halo.app)
#   make clean       Remove .build and dist
#   make dist        Produce dist/Halo-vX.Y.Z.zip ready for sharing (+ sha256)
#   make dmg         Produce styled dist/Halo-vX.Y.Z.dmg installer (+ sha256)
#   make release     Full pipeline: app + notarize + staple + zip + sha256
#                    (requires HALO_SIGNING_IDENTITY env var + notarytool profile)

SWIFT       ?= swift
APP_NAME    := Halo
DIST_APP    := dist/$(APP_NAME).app
ICONSET     := Resources/$(APP_NAME).iconset
ICNS        := Resources/$(APP_NAME).icns
VERSION     := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist 2>/dev/null)

.PHONY: build test check icon app install run smoke bench clean dist dmg release notarize

# Record the SDK version in the debug binary so it gets the same system look
# as the packaged app; scripts/build-app.sh explains why the linker needs it.
SDK_VERSION := $(shell xcrun --show-sdk-version 2>/dev/null || echo 13.0)
SDK_LINK_FLAGS := -Xlinker -platform_version -Xlinker macos -Xlinker 13.0 -Xlinker $(SDK_VERSION)

build:
	$(SWIFT) build $(SDK_LINK_FLAGS)

test:
	$(SWIFT) test

check:
	bash scripts/check-invariants.sh

icon:
	$(SWIFT) scripts/render-icon.swift $(ICONSET)
	iconutil -c icns $(ICONSET) -o $(ICNS)

app: $(ICNS)
	bash scripts/build-app.sh

$(ICNS):
	$(MAKE) icon

install: app
	@if [ -d "/Applications/$(APP_NAME).app" ]; then \
		echo "==> removing previous /Applications/$(APP_NAME).app"; \
		rm -rf "/Applications/$(APP_NAME).app"; \
	fi
	cp -R $(DIST_APP) /Applications/
	@echo "==> installed: /Applications/$(APP_NAME).app"
	@echo "    open /Applications/$(APP_NAME).app   to launch"

run: app
	open $(DIST_APP)

# Not `smoke: app`: rebuilding replaces dist/Halo.app, which may be the copy
# the developer is running.
smoke:
	bash scripts/smoke.sh

# Like `smoke`, does not depend on `app` so a running dist copy is left alone.
bench:
	bash scripts/bench-perf.sh

clean:
	rm -rf .build dist

dist: app
	@echo "==> packaging Halo-v$(VERSION).zip"
	cd dist && ditto -c -k --sequesterRsrc --keepParent $(APP_NAME).app Halo-v$(VERSION).zip
	@cd dist && shasum -a 256 Halo-v$(VERSION).zip | tee Halo-v$(VERSION).zip.sha256
	@ls -lh dist/Halo-v$(VERSION).zip | awk '{print "    " $$5 "  " $$9}'

dmg: app
	bash scripts/build-dmg.sh

# Notarize a Developer-ID-signed dist/Halo.app and staple the ticket.
# Prerequisite: `xcrun notarytool store-credentials halo-notary` and a
# Developer ID Application certificate in the keychain.
notarize:
	@[ -d "$(DIST_APP)" ] || { echo "error: $(DIST_APP) missing — run \`HALO_SIGNING_IDENTITY=... make app\` first" >&2; exit 1; }
	bash scripts/notarize.sh

# End-to-end release: requires a Developer ID identity + notarytool profile.
# Produces dist/Halo-vX.Y.Z.zip + .sha256 stapled and Gatekeeper-clean.
release:
	@if [ -z "$(HALO_SIGNING_IDENTITY)" ]; then \
		echo "error: HALO_SIGNING_IDENTITY env var unset. See docs/RELEASE.md." >&2; \
		exit 1; \
	fi
	$(MAKE) clean
	$(MAKE) test
	$(MAKE) app
	$(MAKE) notarize
