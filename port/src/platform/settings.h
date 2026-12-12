#pragma once

#include <string>

namespace port {
namespace platform {
bool slowMotionSetting();
bool balanceMeterSetting();
void setBalanceMeterSetting(bool on);
bool platformerModeSetting();
void setPlatformerModeSetting(bool on);
bool skipSplashSetting();
void setSkipSplashSetting(bool on);

namespace settings {

std::string get(const char* key, const std::string& fallback = std::string());
void set(const char* key, const std::string& value);
void erase(const char* key);
bool save();
std::string path();

}
}
}
