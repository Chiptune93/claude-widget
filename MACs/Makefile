.PHONY: build test bundle install setup run serve update clean icon uninstall

# 같은 사람이 만든 다른 앱과 같은 동사를 쓴다.
# 빌드계는 저장소마다 달라도 치는 명령은 같아야 한다.
#
#   build   디버그 빌드        test       전체 테스트
#   bundle  릴리스 .app 조립   install    ~/Applications 에 설치 (돌고 있었으면 다시 띄운다)
#   setup   설치 한 바퀴 — 사전점검 · 설치 · 훅 등록 · 실행 (처음 까는 사람용)
#   run     설치본 실행        serve      포그라운드 실행 (감독자용)
#   update  받아서 재설치      clean      산출물 제거
#   uninstall  설치본과 로그인 항목 제거

APP_NAME := claude-widget
INSTALL_DIR := $(HOME)/Applications
BUILD_DIR_NAME := build
LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
CONFIG ?= debug

build:
	swift build -c $(CONFIG)

test:
	swift test

icon:
	./scripts/make-icon.sh

bundle:
	@mkdir -p "$(BUILD_DIR_NAME)" && touch "$(BUILD_DIR_NAME)/.metadata_never_index"
	CONFIG=release ./scripts/bundle.sh

# 설치본은 저장소 밖에 둔다. build/ 에서 직접 실행하면 저장소를 옮겼을 때 구 경로의
# 앱이 계속 도는데, 실행도 되고 화면도 멀쩡해서 알아채지 못한다.
# 서명은 내용 기준이라 복사해도 유효하다 — 권한·확장속성 보존을 위해 ditto.
install: bundle
# **돌고 있었으면 다시 띄운다.** 설치는 돌던 앱을 반드시 죽이는데(아래), 다시 안 띄우면
# 화면에서 위젯이 사라진 채로 끝난다 — 만든 사람조차 «앱이 죽었나» 로 오해했다(실측).
	bash ./scripts/install-bundle.sh
# 스테이징 사본을 지운다 — build/ 는 ~/Documents 아래라 Spotlight 색인 대상이고,
# 남겨 두면 설치본과 나란히 검색돼 같은 앱이 둘 설치된 것처럼 보인다.
	@$(LSREGISTER) -u "$(BUILD_DIR_NAME)/$(APP_NAME).app" >/dev/null 2>&1 || true
	@rm -rf "$(BUILD_DIR_NAME)/$(APP_NAME).app"

# 처음 까는 사람의 한 줄. install 과 달리 사전점검과 Notification 훅 등록까지 한다 —
# 훅이 빠지면 위젯은 떠도 다른 저장소의 물음이 오지 않는다.
setup:
	./scripts/install.sh

run: install
	@open "$(INSTALL_DIR)/$(APP_NAME).app"

serve: install
	exec "$(INSTALL_DIR)/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)"

# 로그인 항목을 먼저 푼다 — 앱을 지우고 나면 등록만 남아 시스템 설정에
# «찾을 수 없는 항목» 으로 남는다.
uninstall:
	@"$(INSTALL_DIR)/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)" --login-off 2>/dev/null || true
	@pkill -f "^$(INSTALL_DIR)/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)" 2>/dev/null || true
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "🗑  제거됨: $(INSTALL_DIR)/$(APP_NAME).app"

# 받아서 재설치 — 다른 기계에서 최신으로 맞출 때의 한 줄.
# **fast-forward 만** 받는다. 로컬에 커밋이 있으면 멈추고 사람이 판단한다.
update:
	git -C .. pull --ff-only
	@$(MAKE) install

clean:
	swift package clean
	rm -rf "$(BUILD_DIR_NAME)"
