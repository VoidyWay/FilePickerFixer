NAME        := FilePickerFixer
MIN_IOS     := 15.0
BUILD       := build
DYLIB       := $(BUILD)/$(NAME).dylib

IOS_CC      := xcrun -sdk iphoneos clang
SIM_CC      := xcrun -sdk iphonesimulator clang
CFLAGS      := -fobjc-arc -Os -Wall -Wextra -Werror
DYLIB_FLAGS := -dynamiclib -install_name @rpath/$(NAME).dylib -framework Foundation -framework Security -framework UniformTypeIdentifiers

SAMPLE_SRC  := SampleApp/main.m
SAMPLE_LIBS := -framework UIKit -framework Foundation -framework UniformTypeIdentifiers -rpath @executable_path/Frameworks

.PHONY: all test sample sample-device sample-lc clean

LC_NAME     := LiveContainerFilePicker
LC_DYLIB    := $(BUILD)/$(LC_NAME).dylib

# Release dylibs: arm64 + arm64e, iOS 15+, ad-hoc signed.
all: $(DYLIB) $(LC_DYLIB)

$(DYLIB): src/FilePickerFixer.m src/FPFAppID.h
	@mkdir -p $(BUILD)
	$(IOS_CC) -arch arm64 -arch arm64e -miphoneos-version-min=$(MIN_IOS) $(CFLAGS) $(DYLIB_FLAGS) -o $@ $<
	codesign -f -s - $@

# Standalone port of LiveContainer's file picker fix.
$(LC_DYLIB): src/LiveContainerFilePicker.m
	@mkdir -p $(BUILD)
	$(IOS_CC) -arch arm64 -arch arm64e -miphoneos-version-min=$(MIN_IOS) $(CFLAGS) -dynamiclib \
		-install_name @rpath/$(LC_NAME).dylib -framework Foundation -framework UIKit \
		-framework Security -framework UniformTypeIdentifiers -o $@ $<
	codesign -f -s - $@

# Unit tests for the ID logic, run on the macOS host.
test: $(BUILD)/AppIDTests
	$<

$(BUILD)/AppIDTests: tests/AppIDTests.m src/FPFAppID.h
	@mkdir -p $(BUILD)
	xcrun clang $(CFLAGS) -framework Foundation -framework UniformTypeIdentifiers -o $@ $<

# Sample app for the iOS Simulator, with the fixer dylib linked in.
# Its signature carries a mismatched application-identifier so the fix kicks in.
SIM_APP := $(BUILD)/sim/FPFSample.app
sample: $(SIM_APP)/FPFSample

$(SIM_APP)/FPFSample: $(SAMPLE_SRC) SampleApp/Info.plist SampleApp/Sample.entitlements src/FilePickerFixer.m src/FPFAppID.h
	@mkdir -p $(SIM_APP)/Frameworks
	$(SIM_CC) -arch arm64 -arch x86_64 -mios-simulator-version-min=$(MIN_IOS) $(CFLAGS) $(DYLIB_FLAGS) \
		-o $(SIM_APP)/Frameworks/$(NAME).dylib src/FilePickerFixer.m
	$(SIM_CC) -arch arm64 -arch x86_64 -mios-simulator-version-min=$(MIN_IOS) $(CFLAGS) $(SAMPLE_LIBS) \
		$(SIM_APP)/Frameworks/$(NAME).dylib \
		-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker SampleApp/Sample.entitlements \
		-o $(SIM_APP)/FPFSample $(SAMPLE_SRC)
	cp SampleApp/Info.plist $(SIM_APP)/Info.plist
	codesign -f -s - $(SIM_APP)/Frameworks/$(NAME).dylib
	codesign -f -s - $(SIM_APP)

# Sample app for a device (unsigned for distribution: re-sign it with your signer of choice).
DEV_APP := $(BUILD)/device/FPFSample.app
sample-device: $(DYLIB) $(SAMPLE_SRC) SampleApp/Info.plist
	@mkdir -p $(DEV_APP)/Frameworks
	cp $(DYLIB) $(DEV_APP)/Frameworks/
	$(IOS_CC) -arch arm64 -miphoneos-version-min=$(MIN_IOS) $(CFLAGS) $(SAMPLE_LIBS) \
		$(DEV_APP)/Frameworks/$(NAME).dylib -o $(DEV_APP)/FPFSample $(SAMPLE_SRC)
	cp SampleApp/Info.plist $(DEV_APP)/Info.plist
	codesign -f -s - $(DEV_APP)
	cd $(BUILD)/device && mkdir -p Payload && rm -rf Payload/FPFSample.app && cp -R FPFSample.app Payload/ \
		&& rm -f FPFSample.ipa && zip -qr FPFSample.ipa Payload
	@echo "Built $(BUILD)/device/FPFSample.ipa"

clean:
	rm -rf $(BUILD)
