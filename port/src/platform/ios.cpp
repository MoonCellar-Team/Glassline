#ifdef MEDECOMP_IOS

#include <SDL.h>
#include <dirent.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <string>

#include "port/files.h"
#include "port/platform.h"
#include "process.h"
#include "settings.h"

namespace port {
namespace platform {

namespace {

bool writeFile(const std::string& path, const std::string& data) {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) return false;
    bool ok = fwrite(data.data(), 1, data.size(), f) == data.size();
    return fclose(f) == 0 && ok;
}

void fontConfig(const std::string& dir) {
    std::string conf = dir + "/fonts.conf";
    mkdir((dir + "/fontconfig").c_str(), 0755);
    writeFile(conf, "<?xml version=\"1.0\"?>\n<!DOCTYPE fontconfig SYSTEM \"urn:fontconfig:fonts.dtd\">\n"
                    "<fontconfig>\n  <dir>/System/Library/Fonts</dir>\n  <dir>/System/Library/Fonts/Core</dir>\n"
                    "  <dir>/System/Library/Fonts/CoreUI</dir>\n  <dir>/System/Library/Fonts/CoreAddition</dir>\n"
                    "  <dir>/System/Library/Fonts/Supplemental</dir>\n"
                    "  <cachedir>" + dir + "/fontconfig</cachedir>\n</fontconfig>\n");
    setenv("FONTCONFIG_FILE", conf.c_str(), 1);
}

std::string findGame(const std::string& dir) {
    std::string found;
    if (DIR* d = opendir(dir.c_str())) {
        while (dirent* e = readdir(d)) {
            std::string name = e->d_name;
            size_t n = name.size();
            if (n > 4 && (name.compare(n - 4, 4, ".ipa") == 0 || name.compare(n - 4, 4, ".app") == 0)) {
                found = dir + "/" + name;
                break;
            }
        }
        closedir(d);
    }
    return found;
}

}

std::string iosDocuments() {
    const char* home = getenv("HOME");
    return std::string(home && *home ? home : ".") + "/Documents";
}

std::string iosFindGame() { return findGame(iosDocuments()); }

// Safe area in points, the unit of an SDL window on iOS. SDL2 does not report it, and Objective-C cannot be called from this binary (the port has
// its own objc_msgSend for the game code), so this goes by the screen's shape: phones with a sensor housing are
// longer than 2:1 and need room at both ends in landscape; every device has the home indicator at the bottom.
void iosWindowInsets(SDL_Window* window, int* left, int* top, int* right, int* bottom) {
    int w = 0, h = 0;
    SDL_GetWindowSize(window, &w, &h);
    const bool tall = w > 0 && h > 0 && std::max(w, h) >= 2 * std::min(w, h);
    *left = *right = tall && w > h ? 62 : 0;
    *top = tall && w < h ? 62 : 0;
    *bottom = 21;
}

void iosStartup() {
    const std::string files = iosDocuments();
    mkdir(files.c_str(), 0755);
    setenv("MEDECOMP_DATA", files.c_str(), 0);
    SDL_SetHint(SDL_HINT_MOUSE_TOUCH_EVENTS, "0");
    SDL_SetHint(SDL_HINT_ACCELEROMETER_AS_JOYSTICK, "0");
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
    std::string app = process::selfPath();
    app = app.substr(0, app.find_last_of('/'));
    if (app.empty() || chdir(app.c_str()) != 0) fprintf(stderr, "medecomp: no resource folder %s\n", app.c_str());
    fontConfig(files);
    std::string game = settings::get("game");
    struct stat st;
    if (!game.empty() && stat(game.c_str(), &st) != 0) game.clear();
    if (game.empty()) game = findGame(files);
    if (!game.empty() && !getenv("MEDECOMP_GAME")) setenv("MEDECOMP_GAME", game.c_str(), 1);
    fprintf(stderr, "medecomp: iOS, player folder %s, game copy %s\n", files.c_str(),
            game.empty() ? "not chosen" : game.c_str());
}

namespace {
// The port has its own objc_msgSend for the game code, so the real Objective-C runtime is reached by handle.
void openUrlOnMain(void* context) {
    std::string* url = static_cast<std::string*>(context);
    static void* objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_LAZY | RTLD_LOCAL);
    void* (*getClass)(const char*) = objc ? reinterpret_cast<void* (*)(const char*)>(dlsym(objc, "objc_getClass")) : nullptr;
    void* (*selector)(const char*) = objc ? reinterpret_cast<void* (*)(const char*)>(dlsym(objc, "sel_registerName")) : nullptr;
    void* send = objc ? dlsym(objc, "objc_msgSend") : nullptr;
    bool sent = false;
    if (getClass && selector && send) {
        auto get = reinterpret_cast<void* (*)(void*, void*)>(send);
        auto withText = reinterpret_cast<void* (*)(void*, void*, const char*)>(send);
        auto withObject = reinterpret_cast<void* (*)(void*, void*, void*)>(send);
        auto open = reinterpret_cast<void (*)(void*, void*, void*, void*, void*)>(send);
        void* text = withText(getClass("NSString"), selector("stringWithUTF8String:"), url->c_str());
        void* link = text ? withObject(getClass("NSURL"), selector("URLWithString:"), text) : nullptr;
        void* app = get(getClass("UIApplication"), selector("sharedApplication"));
        void* options = get(getClass("NSDictionary"), selector("dictionary"));
        if (link && app && options) {
            open(app, selector("openURL:options:completionHandler:"), link, options, nullptr);
            sent = true;
        }
    }
    if (!sent) fprintf(stderr, "medecomp: cannot open %s\n", url->c_str());
    delete url;
}
}

// SDL_OpenURL calls -[UIApplication openURL:], which iOS 18 and newer ignore: the link goes through
// openURL:options:completionHandler:, on the main thread.
void iosOpenUrl(const std::string& url) {
    dispatch_async_f(dispatch_get_main_queue(), new std::string(url), openUrlOnMain);
}

// iOS has no way to relaunch an app. exec of the app's own binary works in the Simulator; where the
// system refuses it, the app closes and the player opens it again.
void appRestart() {
    std::string self = process::selfPath();
    fflush(stdout);
    fflush(stderr);
    if (!self.empty()) {
        char* argv[] = {&self[0], nullptr};
        execv(self.c_str(), argv);
    }
    fprintf(stderr, "medecomp: cannot restart in place, closing\n");
    exit(0);
}

}
}

#endif
