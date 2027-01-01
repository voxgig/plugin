# The fsharp port.
#
# No package references, so every target runs offline: the one package a
# build restores, FSharp.Core, comes with the SDK.

DOTNET ?= dotnet

export DOTNET_CLI_TELEMETRY_OPTOUT = 1
export DOTNET_NOLOGO = 1

.PHONY: test build inspect clean

test: build
	@$(DOTNET) test/bin/Debug/net8.0/Runner.dll

build:
	@$(DOTNET) build test/Runner.fsproj --nologo -v q

inspect:
	@printf "dotnet %s\n" "$$($(DOTNET) --version)"

clean:
	@rm -rf src/bin src/obj test/bin test/obj
