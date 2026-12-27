APP := .build/Usage\ Dashboard.app
CONTENTS := $(APP)/Contents
WEB := Web/index.html Web/style.css Web/limits.js Web/attribution.js Web/dashboard.js Web/threads.js Web/reviews.js Web/flight.css Web/flight.js
SWIFT := swiftc -O -module-cache-path .build/modules -target $(shell uname -m)-apple-macosx14.0
.PHONY: build run test
build: $(CONTENTS)/MacOS/Dashboard

$(CONTENTS)/MacOS/Dashboard: Sources/*.swift Sources/Info.plist LICENSE THIRD_PARTY_NOTICES.md $(WEB) .build/Dashboard.icns Makefile
	@mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	$(SWIFT) Sources/*.swift -o "$@"
	cp Sources/Info.plist $(CONTENTS)
	cp $(WEB) LICENSE THIRD_PARTY_NOTICES.md $(CONTENTS)/Resources
	cp .build/Dashboard.icns $(CONTENTS)/Resources
	codesign --force -s - $(APP)

.build/Dashboard.icns: assets/icon.svg Tools/Icon.swift
	@mkdir -p .build/Dashboard.iconset
	swift -module-cache-path .build/modules Tools/Icon.swift
	iconutil -c icns .build/Dashboard.iconset -o $@

run: build
	swift -module-cache-path .build/modules Tools/QuitBuild.swift $(APP)
	open $(APP) $(OPEN_ARGS)

test: build
	$(SWIFT) Sources/Provider.swift Sources/EnvironmentCache.swift Sources/CacheMonitor.swift Sources/Attribution.swift Sources/PersonalUsage.swift Tests/Cache.swift -o .build/test-cache
	.build/test-cache
	$(SWIFT) Sources/Provider.swift Sources/Attribution.swift Sources/PersonalUsage.swift Sources/ThreadUsage.swift Sources/Reviews.swift Sources/InFlight.swift Sources/MainHistory.swift Sources/ModelRates.swift Tests/Threads.swift Tests/FlightRecords.swift -o .build/test-threads
	.build/test-threads
	node --test Tests/*.test.js

.PHONY: layout
layout: build
	$(SWIFT) -parse-as-library Sources/FlightBridge.swift Sources/Reviews.swift Sources/InFlight.swift Sources/MainHistory.swift Tests/Layout.swift -o .build/test-layout
	.build/test-layout
