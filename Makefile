.PHONY: setup db migrate api worker test test-live ios ios-test ios-uitest all-tests

setup:            ## install backend deps, create databases, run migrations, generate Xcode project
	cd backend && uv sync
	./scripts/dev.sh setup
	cd ios && xcodegen generate

db:
	./scripts/dev.sh db

migrate:
	cd backend && uv run alembic upgrade head

api:              ## run the API on http://127.0.0.1:8000 (docs at /docs)
	./scripts/dev.sh api

worker:           ## run the background job worker (when TRIPLUNE_JOB_RUNNER=arq)
	cd backend && uv run arq app.jobs.runner.WorkerSettings

test:             ## backend unit + API tests (mocked providers)
	cd backend && uv run pytest -q

test-live:        ## backend tests against real open-data providers (network)
	cd backend && uv run pytest -m live -q

ios:              ## build the iOS app for the simulator
	cd ios && xcodegen generate && xcodebuild -project TripLune.xcodeproj -scheme TripLune -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/dd build

ios-test:         ## iOS unit tests
	cd ios && xcodebuild test -project TripLune.xcodeproj -scheme TripLune -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/dd -only-testing:TripLuneTests

ios-uitest:       ## iOS UI tests (simulator)
	cd ios && xcodebuild test -project TripLune.xcodeproj -scheme TripLune -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/dd -only-testing:TripLuneUITests

all-tests: test ios-test ios-uitest
