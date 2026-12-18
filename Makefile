.PHONY: bridge unit widget watcher-test installer-test test install uninstall

bridge:
	cd bridge && swift build -c release

unit:
	cd bridge && swift test

widget:
	cd widget && ./build.sh

watcher-test: widget
	@cd widget && swiftc -parse-as-library -o dist/watcher-test tests/watcher.swift \
		../SharedModels/Sources/AgentBridgeModels/Models.swift Sources/StateFileWatcher.swift && \
		./dist/watcher-test

installer-test:
	@python3 scripts/test_merge_agent_hooks.py
	@python3 scripts/test_t3_stack.py

test: unit bridge widget watcher-test installer-test
	python3 scripts/test-private-hooks.py
	@rm -f /tmp/ab-test-state.json; set -e; export AGENTBRIDGE_TEST_TOKEN=$$(python3 -c 'import secrets; print(secrets.token_hex(32))'); (cd bridge && AGENTBRIDGE_PORT=39390 AGENTBRIDGE_STATE=/tmp/ab-test-state.json exec ./.build/release/AgentBridge -usageEnabled NO > /tmp/ab-test.log 2>&1) & \
	pid=$$!; trap 'kill $$pid 2>/dev/null || true' EXIT; set -e; \
	for attempt in $$(seq 1 20); do curl -fsS localhost:39390/v1/health > /dev/null && break; test $$attempt -lt 20 || { cat /tmp/ab-test.log >&2; exit 1; }; sleep 0.25; done; \
	echo "bridge health: OK"; \
	test "$$(curl -s -o /dev/null -w '%{http_code}' -X POST localhost:39390/v1/event)" = 401; \
	test "$$(curl -s -o /dev/null -w '%{http_code}' localhost:39390/v1/state)" = 401; \
	for event in stop thinking prompt; do \
	  curl -fsS -H "Authorization: Bearer $$AGENTBRIDGE_TEST_TOKEN" -X POST localhost:39390/v1/event -d "{\"agent\":\"codex\",\"event\":\"$$event\"}" >/dev/null; \
	  expected=responseReady; if test "$$event" = prompt; then expected=thinking; fi; \
	  curl -fsS -H "Authorization: Bearer $$AGENTBRIDGE_TEST_TOKEN" localhost:39390/v1/state | grep -q "$$expected"; \
	done; \
	curl -fsS -H "Authorization: Bearer $$AGENTBRIDGE_TEST_TOKEN" -X POST localhost:39390/v1/event -d '{"agent":"claude","event":"tool_start","tool":"Edit","detail":"x"}' > /dev/null; echo "event: OK"; \
	curl -fsS -H "Authorization: Bearer $$AGENTBRIDGE_TEST_TOKEN" localhost:39390/v1/state | grep -q "working"; echo "state: OK"; \
	for attempt in $$(seq 1 20); do grep -q '"working"' /tmp/ab-test-state.json 2>/dev/null && break; test $$attempt -lt 20 || { echo "state file never showed working" >&2; exit 1; }; sleep 0.1; done; \
	echo "state file: OK"; \
	curl -fsS -H "Authorization: Bearer $$AGENTBRIDGE_TEST_TOKEN" localhost:39390/v1/state | grep -q '"memory"'; echo "memory: OK"; \
	echo '{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/tmp/hook.swift"}}' \
	  | AGENTBRIDGE_PORT=39390 ./bridge/.build/release/AgentBridgeHook claude; \
	for attempt in $$(seq 1 20); do grep -q '"Read"' /tmp/ab-test-state.json 2>/dev/null && break; test $$attempt -lt 20 || { echo "swift hook never reached the bridge" >&2; exit 1; }; sleep 0.1; done; \
	echo "swift hook: OK"
	@cd widget && swiftc -o dist/smoke-test tests/smoke.swift && ./dist/smoke-test
	@cd widget && ./dist/smoke-test AgentStack.pock
	@cd widget && swiftc -D RENDER_TEST -parse-as-library -o dist/render-test tests/render.swift ../SharedModels/Sources/AgentBridgeModels/Models.swift Sources/*.swift -I dist -L dist/lib -lPockKit -Xlinker -rpath -Xlinker "$$PWD/dist/lib" && ./dist/render-test

install:
	./install.sh

uninstall:
	./uninstall.sh
