.PHONY: test app check install

test:
	swift test

check:
	./Scripts/check-no-network.sh

app:
	./Scripts/package-app.sh

install:
	./Scripts/install-app.sh
