#include <math.h>
#include <stdio.h>
#ifdef __EMSCRIPTEN__
#include <emscripten/em_asm.h>
#endif

#include <atomic>
#include <cmath>

#include "game/PhotoPicker.h"
#include "platform/PhotoPickerImpl.h"
#include "port/objc.h"
#include "port/platform.h"
#include "runtime/midp/AccelerometerIPhone.h"

using port::objc::Class;
using port::objc::Message;
using port::objc::NSObjectClass;
using port::objc::Object;

namespace {

struct AccelerometerObject : Object {
    midp::AccelerometerIPhone* owner = nullptr;
    AccelerometerObject();
    ~AccelerometerObject();
};

const Class kAccelerometer = {
    {"iPhoneAccelerometer", port::objc::destroyAs<AccelerometerObject>, nullptr}, &NSObjectClass, {}};

AccelerometerObject* s_delegate;
std::atomic<float> s_tilt{0.0f};

const float kDriftMax = 0.55f;
const float kDriftRate = 0.30f;
const float kDriftCenter = 0.9f;
float s_drift;
bool s_deviceTilt;

const float kBeamSeed = 0.04f;
const float kBeamTip = 0.9f;
float s_beam;
bool s_beamOn;
unsigned s_beamCount;

AccelerometerObject::AccelerometerObject() : Object(&kAccelerometer) {}
AccelerometerObject::~AccelerometerObject() {
    if (s_delegate == this) s_delegate = nullptr;
}

struct PickerObject : Object {
    PhotoPicker* manager = nullptr;
    PickerObject();
};

void* pickerShow(Object* self, Message&) {
    CFRetain(self);
    port::objc::onMainThread([self] {
        static_cast<PickerObject*>(self)->manager->photoCancel();
        CFRelease(self);
    }, false);
    return nullptr;
}

void* pickerHide(Object*, Message&) { return nullptr; }

void* pickerSaved(Object* self, Message& m) {
    va_arg(*m.args, void*);
    void* error = va_arg(*m.args, void*);
    PhotoPicker* manager = static_cast<PickerObject*>(self)->manager;
    manager->m_saveFailed = error != nullptr;
    manager->m_saveDone = true;
    return nullptr;
}

const Class kPhotoPicker = {
    {"PhotoPickerImpl", port::objc::destroyAs<PickerObject>, nullptr},
    &NSObjectClass,
    {{"show", pickerShow}, {"hide", pickerHide}, {"image:didFinishSavingWithError:contextInfo:", pickerSaved}},
};

PickerObject::PickerObject() : Object(&kPhotoPicker) {}

}

iPhoneAccelerometer* iPhoneAccelerometer::alloc() {
    return reinterpret_cast<iPhoneAccelerometer*>(new AccelerometerObject());
}

iPhoneAccelerometer* iPhoneAccelerometer::initWithCppInterface(midp::AccelerometerIPhone* owner) {
    AccelerometerObject* a = reinterpret_cast<AccelerometerObject*>(this);
    a->owner = owner;
    s_delegate = a;
    return this;
}

void iPhoneAccelerometer::release() { CFRelease(this); }

PhotoPickerImpl* PhotoPickerImpl::alloc() { return reinterpret_cast<PhotoPickerImpl*>(new PickerObject()); }

PhotoPickerImpl* PhotoPickerImpl::initWithManager(PhotoPicker* manager) {
    reinterpret_cast<PickerObject*>(this)->manager = manager;
    return this;
}

namespace port {
namespace platform {

void setTilt(float tilt) { s_tilt = tilt < -1 ? -1 : tilt > 1 ? 1 : tilt; }

void tiltFromDevice(float tilt) {
    s_deviceTilt = true;
    setTilt(tilt);
}

void tiltDrift(float dir, bool hold, float seconds) {
    if (dir > 1) dir = 1;
    if (dir < -1) dir = -1;
    if (dir != 0) {
        s_drift += dir * kDriftRate * seconds;
        if (s_drift > kDriftMax) s_drift = kDriftMax;
        if (s_drift < -kDriftMax) s_drift = -kDriftMax;
    } else if (!hold) {
        float back = kDriftCenter * seconds;
        if (s_drift > 0) {
            s_drift = s_drift > back ? s_drift - back : 0.0f;
        } else if (s_drift < 0) {
            s_drift = s_drift < -back ? s_drift + back : 0.0f;
        }
    }
    if (s_deviceTilt && dir == 0 && s_drift == 0) return;
    setTilt(s_drift);
}

void tiltBeam(bool onBeam, float seconds) {
    if (!onBeam) {
        s_beam = 0.0f;
        s_beamOn = false;
        return;
    }
    if (!s_beamOn) {
        s_beamOn = true;
        unsigned h = ++s_beamCount * 2654435761u;
        s_beam = (h >> 16 & 1) ? kBeamSeed : -kBeamSeed;
    }
    s_beam += (s_tilt + s_beam) * kBeamTip * seconds;
    if (s_beam > 1.0f) s_beam = 1.0f;
    if (s_beam < -1.0f) s_beam = -1.0f;
}

void tiltBalanceReset() {
    s_drift = 0.0f;
    s_beam = 0.0f;
    s_beamOn = false;
    if (!s_deviceTilt) setTilt(0.0f);
}

float tilt() {
    float t = s_tilt + s_beam;
    return t < -1 ? -1 : t > 1 ? 1 : t;
}

void accelerate(float tilt) {
    if (!s_delegate || !s_delegate->owner) return;
    float a = tilt * float(M_PI / 2);
    s_delegate->owner->accelerate(0.0f, -sinf(a), -cosf(a));
}

void runAccelerometer() {
#ifdef __EMSCRIPTEN__
    double t = MAIN_THREAD_EM_ASM_DOUBLE({ return Module.medecompTilt; });
    if (!std::isnan(t)) {
        static bool told;
        if (!told) fprintf(stderr, "medecomp: наклон — от устройства (deviceorientation), сейчас %.2f\n", t);
        told = true;
        tiltFromDevice(float(t));
    }
#endif
    accelerate(tilt());
}

}
}
