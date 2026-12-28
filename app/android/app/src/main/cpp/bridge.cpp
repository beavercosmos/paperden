#include <android/bitmap.h>
#include <jni.h>

#include <opencv2/imgproc.hpp>

#include "scan.hpp"

namespace {
struct Pixels {
    JNIEnv *env;
    jobject bitmap;
    cv::Mat rgba;

    Pixels(JNIEnv *e, jobject b) : env(e), bitmap(b) {
        AndroidBitmapInfo info;
        void *data = nullptr;
        if (AndroidBitmap_getInfo(env, bitmap, &info) == 0 && info.format == ANDROID_BITMAP_FORMAT_RGBA_8888 && AndroidBitmap_lockPixels(env, bitmap, &data) == 0)
            rgba = cv::Mat(int(info.height), int(info.width), CV_8UC4, data, info.stride);
    }
    ~Pixels() { if (!rgba.empty()) AndroidBitmap_unlockPixels(env, bitmap); }
    cv::Mat bgr() const { cv::Mat m; cv::cvtColor(rgba, m, cv::COLOR_RGBA2BGR); return m; }
};

// Eight coordinates, how sure it is, and 1 when it is a card.
jfloatArray answer(JNIEnv *env, const std::vector<cv::Point2f> &q, float sure, bool card) {
    if (q.size() != 4) return nullptr;
    float v[10];
    for (int i = 0; i < 4; i++) { v[2 * i] = q[i].x; v[2 * i + 1] = q[i].y; }
    v[8] = sure;
    v[9] = card;
    jfloatArray out = env->NewFloatArray(10);
    env->SetFloatArrayRegion(out, 0, 10, v);
    return out;
}

std::vector<cv::Point2f> cornersOf(JNIEnv *env, jfloatArray a) {
    float v[8];
    env->GetFloatArrayRegion(a, 0, 8, v);
    return {{v[0], v[1]}, {v[2], v[3]}, {v[4], v[5]}, {v[6], v[7]}};
}

jobject bitmapOf(JNIEnv *env, const cv::Mat &m) {
    jclass kind = env->FindClass("android/graphics/Bitmap"), config = env->FindClass("android/graphics/Bitmap$Config");
    jobject argb = env->GetStaticObjectField(config, env->GetStaticFieldID(config, "ARGB_8888", "Landroid/graphics/Bitmap$Config;"));
    jobject out = env->CallStaticObjectMethod(kind, env->GetStaticMethodID(kind, "createBitmap", "(IILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;"), m.cols, m.rows, argb);
    if (env->ExceptionCheck() || !out) return nullptr;
    Pixels p(env, out);
    cv::cvtColor(m, p.rgba, m.channels() == 1 ? cv::COLOR_GRAY2RGBA : cv::COLOR_BGR2RGBA);
    return out;
}

template <class F> auto guarded(JNIEnv *env, F job) -> decltype(job()) {
    try { return job(); }
    catch (const std::exception &e) { if (!env->ExceptionCheck()) env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), e.what()); }
    return nullptr;
}
}  // namespace

extern "C" JNIEXPORT jfloatArray JNICALL Java_com_beavercosmos_paperden_Scan_find(JNIEnv *env, jobject, jobject bitmap, jboolean exact, jboolean card, jfloatArray expected, jfloat weight) {
    return guarded(env, [&]() -> jfloatArray {
        Pixels p(env, bitmap);
        if (p.rgba.empty()) return nullptr;
        cv::Mat im = p.bgr();
        scan::Hint hint;
        if (expected) { hint.corners = cornersOf(env, expected); hint.weight = weight; }
        scan::Found f = scan::find(im, card ? scan::CARD : scan::PAPER, hint);
        if (f.corners.size() == 4 && exact) f.corners = scan::refine(im, f.corners);
        return answer(env, f.corners, f.sure, card || (f.corners.size() == 4 && scan::isCard(f.corners, im.size())));
    });
}

// A frame of the running camera: brightness and colour planes, as Android gives them.
extern "C" JNIEXPORT jfloatArray JNICALL Java_com_beavercosmos_paperden_Scan_findInFrame(JNIEnv *env, jobject, jobject y, jobject u, jobject v, jint w, jint h, jint yRow, jint uvRow, jint uvStep, jboolean card, jfloatArray expected, jfloat weight) {
    return guarded(env, [&]() -> jfloatArray {
        auto *py = static_cast<uint8_t *>(env->GetDirectBufferAddress(y)), *pu = static_cast<uint8_t *>(env->GetDirectBufferAddress(u)), *pv = static_cast<uint8_t *>(env->GetDirectBufferAddress(v));
        if (!py || !pu || !pv) return nullptr;
        cv::Mat half(h / 2, w / 2, CV_8UC3), bgr;
        for (int r = 0; r < h / 2; r++) {
            auto *out = half.ptr<cv::Vec3b>(r);
            const uint8_t *a = py + 2 * r * yRow, *b = a + yRow, *cu = pu + r * uvRow, *cv_ = pv + r * uvRow;
            for (int c = 0; c < w / 2; c++) out[c] = {uint8_t((a[2 * c] + a[2 * c + 1] + b[2 * c] + b[2 * c + 1]) / 4), cv_[c * uvStep], cu[c * uvStep]};
        }
        cv::cvtColor(half, bgr, cv::COLOR_YCrCb2BGR);
        scan::Hint hint;
        if (expected) {
            hint.corners = cornersOf(env, expected);
            for (auto &p : hint.corners) p *= 0.5f;
            hint.weight = weight;
        }
        scan::Found f = scan::find(bgr, card ? scan::CARD : scan::PAPER, hint);
        for (auto &p : f.corners) p *= 2;
        return answer(env, f.corners, f.sure, card || f.card);
    });
}

extern "C" JNIEXPORT jobject JNICALL Java_com_beavercosmos_paperden_Scan_make(JNIEnv *env, jobject, jobject bitmap, jfloatArray corners, jint look, jboolean card) {
    return guarded(env, [&]() -> jobject {
        cv::Mat im;
        { Pixels p(env, bitmap); if (p.rgba.empty()) return nullptr; im = p.bgr(); }
        scan::Shape shape = card ? scan::CARD : scan::PAPER;
        if (corners) im = scan::straighten(im, cornersOf(env, corners), shape);
        return bitmapOf(env, scan::clean(im, static_cast<scan::Look>(look), shape));
    });
}
