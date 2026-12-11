.PHONY: build app debug-app run test clean

build:
	swift build

app:
	chmod +x scripts/build_app.sh
	./scripts/build_app.sh release

debug-app:
	chmod +x scripts/build_app.sh
	./scripts/build_app.sh debug

run: app
	open build/MyGrammar.app

test:
	swift test --enable-swift-testing --disable-xctest

clean:
	swift package clean
	rm -rf build
