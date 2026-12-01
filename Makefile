VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
.DEFAULT_GOAL := package
.PHONY: app test probe preview package verify
app: package

test:
	/bin/bash scripts/test.sh

probe:
	/bin/bash scripts/probe.sh

preview:
	/bin/bash scripts/preview.sh

verify:
	/bin/bash scripts/dmg.sh verify build/KeymapLikeWindows-$(VERSION).dmg

package:
	/bin/bash scripts/package.sh
