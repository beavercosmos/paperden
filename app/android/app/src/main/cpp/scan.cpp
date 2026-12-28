#include "scan.hpp"

#include <algorithm>
#include <cmath>
#include <functional>
#include <numeric>
#include <set>

#include <opencv2/geometry.hpp>
#include <opencv2/imgproc.hpp>

using cv::Mat;
using cv::Point2f;
using Quad = std::vector<Point2f>;

namespace scan {
namespace {

constexpr int SIDE = 400;

float dot(Point2f a, Point2f b) { return a.x * b.x + a.y * b.y; }
float len(Point2f a) { return std::sqrt(dot(a, a)); }
Point2f center(const Quad &q) { return (q[0] + q[1] + q[2] + q[3]) * 0.25f; }

template <class T> T middle(std::vector<T> v) {
    if (v.empty()) return T(0);
    std::nth_element(v.begin(), v.begin() + v.size() / 2, v.end());
    return v[v.size() / 2];
}

float percentile(const Mat &m, double part) {
    std::vector<float> v;
    v.reserve(m.total() / 4 + 1);
    Mat f;
    m.convertTo(f, CV_32F);
    for (int y = 0; y < f.rows; y += 2) for (int x = 0; x < f.cols; x += 2) v.push_back(f.at<float>(y, x));
    size_t i = std::min(v.size() - 1, size_t(part / 100 * v.size()));
    std::nth_element(v.begin(), v.begin() + i, v.end());
    return v[i];
}

Quad order(Quad q) {
    Point2f c = center(q);
    std::sort(q.begin(), q.end(), [&](Point2f a, Point2f b) { return std::atan2(a.y - c.y, a.x - c.x) < std::atan2(b.y - c.y, b.x - c.x); });
    auto first = std::min_element(q.begin(), q.end(), [](Point2f a, Point2f b) { return a.x + a.y < b.x + b.y; });
    std::rotate(q.begin(), first, q.end());
    return q;
}

bool shapeOk(const Quad &q, int w, int h) {
    double area = cv::contourArea(q);
    if (area < 0.035 * w * h || area > 0.97 * w * h || !cv::isContourConvex(q)) return false;
    float s[4];
    for (int i = 0; i < 4; i++) s[i] = len(q[(i + 1) % 4] - q[i]);
    if (*std::min_element(s, s + 4) < 0.12f * std::min(w, h)) return false;
    if (std::max(s[0], s[2]) > 2.6f * std::min(s[0], s[2]) || std::max(s[1], s[3]) > 2.6f * std::min(s[1], s[3])) return false;
    float edge = 0.04f * std::max(w, h);
    for (int i = 0; i < 4; i++) {
        Point2f a = q[(i + 3) % 4] - q[i], b = q[(i + 1) % 4] - q[i];
        if (std::abs(dot(a, b)) / (len(a) * len(b) + 1e-6f) > 0.6f) return false;
        if (q[i].x < -edge || q[i].y < -edge || q[i].x > w * 1.04f || q[i].y > h * 1.04f) return false;
    }
    return true;
}

// The photo as the finder sees it: three channels stretched to full contrast, and the strongest edge at every point.
struct View {
    int w, h;
    Mat channel[3], lab, g, gx, gy;
    float floor;

    explicit View(const Mat &im) : w(im.cols), h(im.rows) {
        Mat all, parts[3];
        cv::cvtColor(im, all, cv::COLOR_BGR2Lab);
        cv::split(all, parts);
        g = Mat::zeros(h, w, CV_32F);
        gx = g.clone();
        gy = g.clone();
        for (int i = 0; i < 3; i++) {
            Mat c, x, y;
            cv::medianBlur(parts[i], c, 5);
            float lo = percentile(c, 1), hi = percentile(c, 99), span = std::max(hi - lo, i == 0 ? 28.f : 9.f);
            c.convertTo(c, CV_8U, 255 / span, -lo * 255 / span);
            if (i == 0) cv::morphologyEx(c, c, cv::MORPH_CLOSE, Mat::ones(9, 9, CV_8U)); // print on the paper disappears
            else cv::GaussianBlur(c, c, {5, 5}, 0);
            channel[i] = c;
            float weight = (i == 0 ? 1.f : 0.8f) / 4;
            cv::Sobel(c, x, CV_32F, 1, 0, 3, weight);
            cv::Sobel(c, y, CV_32F, 0, 1, 3, weight);
            Mat m;
            cv::magnitude(x, y, m);
            Mat stronger = m > g;
            m.copyTo(g, stronger);
            x.copyTo(gx, stronger);
            y.copyTo(gy, stronger);
        }
        floor = std::max(9.f, percentile(g, 80));
        cv::GaussianBlur(all, lab, {5, 5}, 0);
    }

    bool holds(int x, int y, int edge) const { return x > edge && y > edge && x < w - 1 - edge && y < h - 1 - edge; }

    // How much of the outline lies on real edges, and how much the inside looks like paper beside the outside.
    float score(const Quad &q) const {
        constexpr int N = 40;
        Point2f c = center(q);
        float low = 1, sum = 0;
        std::vector<float> steps;
        for (int i = 0; i < 4; i++) {
            Point2f a = q[i], d = q[(i + 1) % 4] - a;
            float L = len(d);
            Point2f n(-d.y / L, d.x / L);
            if (dot(c - a, n) < 0) n = -n;
            float side = 0;
            std::vector<float> light, red, yellow;
            for (int k = 0; k < N; k++) {
                Point2f p = a + d * (0.03f + 0.94f * k / (N - 1));
                bool hit = false, seen = false;
                for (int s = -2; s <= 2 && !hit; s++) {
                    int x = cvRound(p.x + n.x * s), y = cvRound(p.y + n.y * s);
                    if (!holds(x, y, 1)) continue;
                    seen = true;
                    float m = g.at<float>(y, x);
                    hit = m > floor && std::abs(gx.at<float>(y, x) * n.x + gy.at<float>(y, x) * n.y) / (m + 1e-6f) > 0.85f;
                }
                side += hit ? 1.f : (seen ? 0.f : 0.25f);
                int ux = cvRound(p.x + n.x * 7), uy = cvRound(p.y + n.y * 7), vx = cvRound(p.x - n.x * 7), vy = cvRound(p.y - n.y * 7);
                if (holds(ux, uy, -1) && holds(vx, vy, -1)) {
                    cv::Vec3b in = lab.at<cv::Vec3b>(uy, ux), out = lab.at<cv::Vec3b>(vy, vx);
                    light.push_back(float(in[0]) - out[0]);
                    red.push_back(float(in[1]) - out[1]);
                    yellow.push_back(float(in[2]) - out[2]);
                }
            }
            side /= N;
            low = std::min(low, side);
            sum += side;
            if (light.size() > 5) steps.push_back(middle(light) / 12 + (std::abs(middle(red)) + std::abs(middle(yellow))) / 10);
        }
        float paper = std::clamp(middle(steps), -1.f, 1.f), area = float(cv::contourArea(q)) / (w * h);
        return (0.5f * low + 0.125f * sum) * (0.72f + 0.28f * paper) * (0.75f + 0.25f * std::min(1.f, area / 0.25f));
    }
};

using Offer = std::function<void(const Quad &)>;

void fromContours(const View &v, const Offer &offer) {
    const Mat grow = Mat::ones(3, 3, CV_8U);
    for (int i = 0; i < 3; i++) {
        std::vector<Mat> masks;
        for (int hi : {30, 70, 140}) {
            Mat e;
            cv::Canny(v.channel[i], e, hi * 0.4, hi);
            cv::dilate(e, e, grow);
            masks.push_back(e);
        }
        Mat unused;
        double cut = cv::threshold(v.channel[i], unused, 0, 255, cv::THRESH_BINARY | cv::THRESH_OTSU);
        for (double f : {0.8, 1.0, 1.2}) {
            Mat m = v.channel[i] > std::min(250.0, cut * f);
            masks.push_back(m);
            if (i > 0) masks.push_back(~m);
        }
        for (Mat &mask : masks) {
            std::vector<std::vector<cv::Point>> outlines;
            cv::findContours(mask, outlines, cv::RETR_LIST, cv::CHAIN_APPROX_SIMPLE);
            for (auto &outline : outlines) {
                if (outline.size() < 4) continue;
                std::vector<cv::Point> hull, corners;
                cv::convexHull(outline, hull);
                if (cv::contourArea(hull) < 0.035 * v.w * v.h) continue;
                double around = cv::arcLength(hull, true);
                for (double e : {0.012, 0.02, 0.035, 0.055, 0.08}) {
                    cv::approxPolyDP(hull, corners, e * around, true);
                    if (corners.size() == 4) offer(order(Quad(corners.begin(), corners.end())));
                    if (corners.size() <= 4) break;
                }
            }
        }
    }
}

constexpr float CARD_RATIO = 85.6f / 53.98f;

struct Line { float turn, away, length; };

float turnBetween(float a, float b) { float d = std::abs(a - b); return std::min(d, float(CV_PI) - d); }

// When something lies on the edge of the page, its outline is broken but its sides still lie on straight lines.
void fromLines(const View &v, const Offer &offer) {
    Mat edges = Mat::zeros(v.h, v.w, CV_8U), e;
    for (const Mat &c : v.channel) { cv::Canny(c, e, 16, 45); edges |= e; }
    std::vector<cv::Vec4i> pieces;
    cv::HoughLinesP(edges, pieces, 1, CV_PI / 180, 28, 0.09 * std::min(v.w, v.h), 8);
    std::vector<Line> lines;
    for (auto &p : pieces) {
        Point2f a(p[0], p[1]), b(p[2], p[3]);
        float turn = std::atan2(b.y - a.y, b.x - a.x);
        if (turn < 0) turn += CV_PI;
        if (turn >= float(CV_PI)) turn -= CV_PI;
        Point2f n(-std::sin(turn), std::cos(turn));
        float away = dot(n, (a + b) * 0.5f);
        bool known = false;
        for (Line &l : lines) {
            float mine = std::abs(l.turn - turn) < 1.5f ? away : -away;
            if (turnBetween(l.turn, turn) < 0.06f && std::abs(l.away - mine) < 6) { l.length += len(b - a); known = true; break; }
        }
        if (!known) lines.push_back({turn, away, len(b - a)});
    }
    std::sort(lines.begin(), lines.end(), [](const Line &a, const Line &b) { return a.length > b.length; });
    if (lines.size() > 16) lines.resize(16);
    auto cross = [](const Line &a, const Line &b, Point2f &out) {
        float ax = -std::sin(a.turn), ay = std::cos(a.turn), bx = -std::sin(b.turn), by = std::cos(b.turn), det = ax * by - ay * bx;
        if (std::abs(det) < 0.25f) return false;
        out = {(a.away * by - ay * b.away) / det, (ax * b.away - a.away * bx) / det};
        return true;
    };
    std::vector<std::pair<int, int>> pairs;
    for (int i = 0; i < int(lines.size()); i++) for (int k = i + 1; k < int(lines.size()); k++)
        if (turnBetween(lines[i].turn, lines[k].turn) < 0.6f) pairs.push_back({i, k});
    for (size_t i = 0; i < pairs.size(); i++) for (size_t k = i + 1; k < pairs.size(); k++) {
        auto [a, b] = pairs[i];
        auto [c, d] = pairs[k];
        if (a == c || a == d || b == c || b == d) continue;
        Quad q(4);
        if (cross(lines[a], lines[c], q[0]) && cross(lines[a], lines[d], q[1]) && cross(lines[b], lines[d], q[2]) && cross(lines[b], lines[c], q[3])) offer(order(q));
    }
}

// What a flat rectangle behind these corners really looks like, seen by the camera of a phone: its width divided by its
// height, the longer side divided by the shorter, and how far its corners are from square. Phone cameras all see about
// the same angle, so this can be worked out from the corners alone.
struct True { float aspect, ratio, skew; };

True trueShape(const Quad &q, float w, float h) {
    using P = cv::Point2d;
    double f = 0.68 * std::hypot(w, h);  // gave the right shape for 97 % of 156 sheets and all of 43 cards
    P p[4];
    for (int i = 0; i < 4; i++) p[i] = P((q[i].x - w / 2) / f, (q[i].y - h / 2) / f);
    auto cross = [](P a, P b) { return a.x * b.y - a.y * b.x; };
    P s = p[0] - p[1] + p[2] - p[3], d1 = p[1] - p[2], d2 = p[3] - p[2];
    double det = cross(d1, d2);
    if (std::abs(det) < 1e-9) return {0, 0, 1};
    double g = cross(s, d2) / det, k = cross(d1, s) / det;
    cv::Vec3d a(p[1].x - p[0].x + g * p[1].x, p[1].y - p[0].y + g * p[1].y, g), b(p[3].x - p[0].x + k * p[3].x, p[3].y - p[0].y + k * p[3].y, k);
    double A = cv::norm(a) + 1e-9, B = cv::norm(b) + 1e-9;
    return {float(A / B), float(std::max(A / B, B / A)), float(std::abs(a.dot(b)) / (A * B))};
}

float likelyCard(const Quad &q, float w, float h) {
    True t = trueShape(q, w, h);
    if (t.ratio <= 0) return 0;
    float r = std::log(t.ratio / CARD_RATIO) / 0.11f, c = t.skew / 0.13f;
    return std::exp(-r * r - c * c);
}

// All long straight edges, each only once, the longest first.
std::vector<Line> edgesOf(const View &v) {
    std::vector<cv::Vec4i> pieces, some;
    Mat e;
    for (const Mat &c : v.channel) for (int high : {36, 120}) {
        cv::Canny(c, e, high == 36 ? 12 : 50, high);
        cv::HoughLinesP(e, some, 1, CV_PI / 180, 24, 0.1 * std::min(v.w, v.h), 7);
        pieces.insert(pieces.end(), some.begin(), some.end());
    }
    auto length = [](const cv::Vec4i &p) { return std::hypot(float(p[2] - p[0]), float(p[3] - p[1])); };
    std::sort(pieces.begin(), pieces.end(), [&](const cv::Vec4i &a, const cv::Vec4i &b) { return length(a) > length(b); });
    std::vector<Line> lines;
    for (auto &p : pieces) {
        Point2f a(p[0], p[1]), b(p[2], p[3]);
        float turn = std::atan2(b.y - a.y, b.x - a.x);
        if (turn < 0) turn += CV_PI;
        if (turn >= float(CV_PI)) turn -= CV_PI;
        bool known = false;
        for (Line &l : lines) {
            Point2f n(-std::sin(l.turn), std::cos(l.turn));
            if (turnBetween(l.turn, turn) < 0.07f && std::max(std::abs(dot(n, a) - l.away), std::abs(dot(n, b) - l.away)) < 3.2f) { l.length += 0.5f * len(b - a); known = true; break; }
        }
        if (!known) lines.push_back({turn, dot(Point2f(-std::sin(turn), std::cos(turn)), (a + b) * 0.5f), len(b - a)});
    }
    std::sort(lines.begin(), lines.end(), [](const Line &a, const Line &b) { return a.length > b.length; });
    if (lines.size() > 44) lines.resize(44);
    return lines;
}

// 1 when the corners lie where they are expected, less when they are far away.
float near(const Quad &q, const Hint &hint, float w) {
    if (hint.corners.size() != 4) return 1;
    float most = 0;
    for (int i = 0; i < 4; i++) {
        float least = 1e9f;
        for (const Point2f &p : q) least = std::min(least, len(p - hint.corners[i]));
        most = std::max(most, least);
    }
    float far = most / (hint.reach * w);
    return 1 - hint.weight * (1 - std::exp(-far * far));
}

// A card. Many guesses are tried, because the shape of a card is known and wrong guesses fall out at once.
Found findCard(const View &v, const Hint &hint) {
    std::vector<Line> l = edgesOf(v);
    const int n = int(l.size());
    const float none = 1e9f, w = float(v.w), h = float(v.h);
    std::vector<Point2f> meet(n * n, Point2f(none, none));
    for (int i = 0; i < n; i++) for (int k = 0; k < n; k++) {
        float ax = -std::sin(l[i].turn), ay = std::cos(l[i].turn), bx = -std::sin(l[k].turn), by = std::cos(l[k].turn), det = ax * by - ay * bx;
        if (std::abs(det) < 0.3f) continue;
        Point2f p((l[i].away * by - ay * l[k].away) / det, (ax * l[k].away - l[i].away * bx) / det);
        if (p.x > -6 && p.y > -6 && p.x < w + 6 && p.y < h + 6) meet[i * n + k] = p;
    }
    Found best;
    best.card = true;
    std::set<std::array<int, 8>> seen;
    auto offer = [&](Quad q) {
        float side = none, area = std::abs((q[2].x - q[0].x) * (q[3].y - q[1].y) - (q[2].y - q[0].y) * (q[3].x - q[1].x)) / 2;
        if (area < 0.03f * w * h || area > 0.97f * w * h) return;
        int sign = 0;
        for (int i = 0; i < 4; i++) {
            Point2f a = q[(i + 1) % 4] - q[i], b = q[(i + 2) % 4] - q[(i + 1) % 4];
            sign += a.x * b.y - a.y * b.x > 0 ? 1 : -1;
            side = std::min(side, len(a));
        }
        if (std::abs(sign) != 4 || side < 0.1f * std::min(w, h)) return;
        float fits = likelyCard(q, w, h);
        if (fits < 0.2f) return;
        q = order(q);
        std::array<int, 8> key;
        for (int i = 0; i < 4; i++) { key[2 * i] = cvRound(q[i].x / 2); key[2 * i + 1] = cvRound(q[i].y / 2); }
        if (!seen.insert(key).second) return;
        float s = v.score(q) * (0.5f + 0.5f * fits) * near(q, hint, w);
        if (s > best.sure) { best.sure = s; best.corners = q; }
    };
    std::vector<std::pair<int, int>> pairs;
    for (int i = 0; i < n; i++) for (int k = i + 1; k < n; k++) if (turnBetween(l[i].turn, l[k].turn) < 0.55f) pairs.push_back({i, k});
    for (size_t i = 0; i < pairs.size(); i++) for (size_t k = i + 1; k < pairs.size(); k++) {
        auto [a, b] = pairs[i];
        auto [c, d] = pairs[k];
        const Point2f &p = meet[a * n + c], &q = meet[a * n + d], &r = meet[b * n + d], &s = meet[b * n + c];
        if (p.x < none && q.x < none && r.x < none && s.x < none) offer({p, q, r, s});
    }
    fromContours(v, offer);
    return best;
}

// How bright the empty paper is at every place. Closing removes the ink but leaves the edge of a shadow where it is.
Mat paperOf(const Mat &im) {
    double k = 320.0 / std::max(im.rows, im.cols);
    auto round = [](int n) { return cv::getStructuringElement(cv::MORPH_ELLIPSE, {n, n}); };
    Mat s, near, wide;
    cv::resize(im, s, {std::max(8, cvRound(im.cols * k)), std::max(8, cvRound(im.rows * k))}, 0, 0, cv::INTER_AREA);
    cv::copyMakeBorder(s, s, 24, 24, 24, 24, cv::BORDER_REPLICATE);
    cv::morphologyEx(s, near, cv::MORPH_CLOSE, round(15));
    cv::medianBlur(near, near, 7);
    cv::dilate(s, wide, round(45));
    cv::GaussianBlur(wide, wide, {0, 0}, 12);
    near.convertTo(near, CV_32F);
    wide.convertTo(wide, CV_32F, 0.5);
    near = cv::max(near, wide);
    cv::GaussianBlur(near, near, {0, 0}, 1.6);
    return near(cv::Rect(24, 24, near.cols - 48, near.rows - 48)).clone();
}

// Works strip by strip, because a whole photo in decimal numbers would need too much memory. Every core takes its own strips.
void eachStrip(const Mat &im, Mat &out, const std::function<void(const Mat &strip, Mat &result, int top)> &job) {
    constexpr int HIGH = 256, EXTRA = 20;
    cv::parallel_for_({0, (im.rows + HIGH - 1) / HIGH}, [&](const cv::Range &strips) {
        for (int i = strips.start; i < strips.end; i++) {
            int y = i * HIGH, from = std::max(0, y - EXTRA), to = std::min(im.rows, y + HIGH + EXTRA), end = std::min(im.rows, y + HIGH);
            Mat result;
            job(im.rowRange(from, to), result, from);
            result.rowRange(y - from, end - from).copyTo(out.rowRange(y, end));
        }
    });
}

// The strip divided by the brightness of its paper: 1 is white.
Mat flat(const Mat &strip, const Mat &paper, int top, cv::Size whole) {
    Mat big, x, y, f;
    x.create(strip.size(), CV_32F);
    y.create(strip.size(), CV_32F);
    float kx = float(paper.cols) / whole.width, ky = float(paper.rows) / whole.height;
    for (int r = 0; r < strip.rows; r++) for (int c = 0; c < strip.cols; c++) {
        x.at<float>(r, c) = (c + 0.5f) * kx - 0.5f;
        y.at<float>(r, c) = (r + top + 0.5f) * ky - 0.5f;
    }
    cv::remap(paper, big, x, y, cv::INTER_LINEAR, cv::BORDER_REPLICATE);
    strip.convertTo(f, CV_32F);
    cv::divide(f, cv::max(big, 1.0), f);
    return cv::min(f, 1.15);
}

// How bright the light on a card is at every place, very smooth, and the colour of the lamp. That is seen on the greyest
// bright parts, because the card's own colours are not light.
struct Light { Mat bright; cv::Vec3f lamp; };

Light lightOf(const Mat &im, Shape shape) {
    double k = 200.0 / std::max(im.rows, im.cols);
    Mat s, b;
    cv::resize(im, s, {std::max(8, cvRound(im.cols * k)), std::max(8, cvRound(im.rows * k))}, 0, 0, cv::INTER_AREA);
    cv::medianBlur(s, s, 3);
    b.create(s.size(), CV_32F);
    for (int y = 0; y < s.rows; y++) for (int x = 0; x < s.cols; x++) {
        cv::Vec3b p = s.at<cv::Vec3b>(y, x);
        b.at<float>(y, x) = (p[0] + p[1] + p[2]) / 6.f + std::max({p[0], p[1], p[2]}) / 2.f;
    }
    cv::copyMakeBorder(b, b, 30, 30, 30, 30, cv::BORDER_REPLICATE);
    cv::dilate(b, b, cv::getStructuringElement(cv::MORPH_ELLIPSE, {41, 41}));
    cv::GaussianBlur(b, b, {0, 0}, 16);
    Light light{b(cv::Rect(30, 30, s.cols, s.rows)).clone(), {1, 1, 1}};
    std::vector<std::pair<float, cv::Vec3f>> seen;
    for (int y = 0; y < s.rows; y++) for (int x = 0; x < s.cols; x++) {
        cv::Vec3b p = s.at<cv::Vec3b>(y, x);
        float mean = (p[0] + p[1] + p[2]) / 3.f;
        if (mean <= 0.72f * light.bright.at<float>(y, x) || mean < 1) continue;
        cv::Vec3f c(p[0] / mean, p[1] / mean, p[2] / mean);
        seen.push_back({std::max({c[0], c[1], c[2]}) - std::min({c[0], c[1], c[2]}), c});
    }
    if (seen.size() > 20) {
        size_t some = seen.size() * 35 / 100;
        std::nth_element(seen.begin(), seen.begin() + some, seen.end(), [](auto &a, auto &b) { return a.first < b.first; });
        for (int i = 0; i < 3; i++) {
            std::vector<float> one;
            for (size_t n = 0; n <= some; n++) one.push_back(seen[n].second[i]);
            light.lamp[i] = std::clamp(middle(one), 0.84f, 1.18f);
        }
        light.lamp *= 3 / (light.lamp[0] + light.lamp[1] + light.lamp[2]);
    }
    if (shape == PAPER) {  // paper has one ground, so its light may also follow the shadow of a hand
        Mat near = paperOf(im), wide;
        cv::resize(light.bright, wide, near.size(), 0, 0, cv::INTER_LINEAR);
        for (int y = 0; y < near.rows; y++) for (int x = 0; x < near.cols; x++) {
            cv::Vec3f p = near.at<cv::Vec3f>(y, x);
            wide.at<float>(y, x) = std::max(wide.at<float>(y, x) * 0.6f, (p[0] + p[1] + p[2]) / 6 + std::max({p[0], p[1], p[2]}) / 2);
        }
        light.bright = wide;
    }
    return light;
}

// One look for paper and cards. Letters get black and the ground gets white, but faces, colours and pale print stay:
// a page that was taken for the wrong kind can still be read.
Mat clear(const Mat &im, Shape shape) {
    constexpr float KNEE = 0.72f, WHITE = 0.94f, LIFT = 0.83f, SHARP = 0.7f, GRAIN = 0.012f, PALE = 0.12f, INK = 0.5f;
    Light light = lightOf(im, shape);
    Mat ground[3], paper, small, f;
    for (int i = 0; i < 3; i++) light.bright.convertTo(ground[i], CV_32F, light.lamp[i]);
    cv::merge(ground, 3, paper);
    double k = 400.0 / std::max(im.rows, im.cols), size = std::max(im.rows, im.cols) / 1600.0;
    cv::resize(im, small, {}, k, k, cv::INTER_AREA);
    cv::transform(flat(small, paper, 0, small.size()), f, cv::Matx13f(1 / 3.f, 1 / 3.f, 1 / 3.f));
    float black = std::min(0.35f, percentile(f, 0.8) * 0.7f), a = (KNEE - black) / (1 - black), ya = std::pow(a, LIFT);
    // Dark places like hair get a little lighter. Pale tones rise softly to white and are not cut off.
    std::vector<float> curve(1201);
    for (int i = 0; i <= 1200; i++) {
        float x = std::max(0.f, (i / 1000.f - black) / (1 - black)), y = std::pow(x, LIFT);
        if (x > a) { float t = 1 - std::min(1.f, (x - a) / (WHITE - a)); y = std::max(y, ya + (1 - ya) * (1 - t * t)); }
        curve[i] = std::min(1.f, y);
    }
    double blur = std::max(0.8, size);
    int stroke = std::clamp(cvRound(11 * size) | 1, 3, 39);
    const Mat thin = cv::getStructuringElement(cv::MORPH_ELLIPSE, {stroke, stroke});
    Mat out(im.size(), CV_8UC3);
    eachStrip(im, out, [&](const Mat &strip, Mat &result, int top) {
        Mat calm, soft, tone, closed;
        cv::bilateralFilter(strip, calm, 7, 16, 3);
        Mat c = flat(calm, paper, top, im.size());
        tone.create(c.size(), CV_32F);
        for (int y = 0; y < c.rows; y++) {
            auto *p = c.ptr<cv::Vec3f>(y);
            float *t = tone.ptr<float>(y);
            for (int x = 0; x < c.cols; x++) t[x] = curve[std::clamp(int((p[x][0] + p[x][1] + p[x][2]) / 3 * 1000 + 0.5f), 0, 1200)];
        }
        cv::morphologyEx(tone, closed, cv::MORPH_CLOSE, thin);
        for (int y = 0; y < c.rows; y++) {
            auto *p = c.ptr<cv::Vec3f>(y);
            const float *t = tone.ptr<float>(y), *around = closed.ptr<float>(y);
            for (int x = 0; x < c.cols; x++) {
                // Thin and dark: a letter or a line. Hair and beards are dark too, but not thin.
                float l = (p[x][0] + p[x][1] + p[x][2]) / 3, deep = around[x] - t[x];
                float to = std::max(0.f, t[x] - INK * std::clamp((deep - 0.10f) / 0.25f, 0.f, 1.f) * deep), times = to / std::max(l, 0.02f);
                float colour = (std::max({p[x][0], p[x][1], p[x][2]}) - std::min({p[x][0], p[x][1], p[x][2]})) * times;
                float keep = times * std::min(1.f, colour / PALE);  // what is almost grey was meant to be grey
                for (int i = 0; i < 3; i++) p[x][i] = to + (p[x][i] - l) * keep;
                float over = std::max(0.f, std::max({p[x][0], p[x][1], p[x][2]}) - 1) * 0.6f;
                for (int i = 0; i < 3; i++) p[x][i] -= over;
            }
        }
        cv::GaussianBlur(c, soft, {0, 0}, blur);
        for (int y = 0; y < c.rows; y++) {
            float *p = c.ptr<float>(y), *q = soft.ptr<float>(y);
            for (int x = 0; x < c.cols * 3; x++) {
                float edge = p[x] - q[x];  // small differences are grain and stay as they are
                p[x] += SHARP * (edge > GRAIN ? edge - GRAIN : edge < -GRAIN ? edge + GRAIN : 0.f);
            }
        }
        c.convertTo(result, CV_8U, 255);
    });
    return out;
}

Mat ink(const Mat &im) {
    Mat paper = paperOf(im), out(im.size(), CV_8U);
    int r = std::max(15, cvRound(std::max(im.rows, im.cols) / 70.0)) | 1;
    Mat grey(im.size(), CV_8U);
    eachStrip(im, grey, [&](const Mat &strip, Mat &result, int top) {
        Mat f;
        cv::cvtColor(flat(strip, paper, top, im.size()), f, cv::COLOR_BGR2GRAY);
        f.convertTo(result, CV_8U, 255);
    });
    Mat g, mean, squares, dev;
    cv::GaussianBlur(grey, grey, {0, 0}, 0.8);
    grey.convertTo(g, CV_32F);
    cv::boxFilter(g, mean, CV_32F, {r, r});
    cv::sqrBoxFilter(g, squares, CV_32F, {r, r});
    cv::sqrt(cv::max(squares - mean.mul(mean), 0.0), dev);
    Mat cut = mean.mul(1 + 0.34 * (dev / 128 - 1));
    Mat((g - cut) * 5 + 128).convertTo(out, CV_8U);
    return out;
}
}  // namespace

Found find(const Mat &bgr, Shape want, Hint hint) {
    float k = float(SIDE) / std::max(bgr.cols, bgr.rows);
    Mat small;
    cv::resize(bgr, small, {cvRound(bgr.cols * k), cvRound(bgr.rows * k)}, 0, 0, cv::INTER_AREA);
    View view(small);
    for (Point2f &p : hint.corners) p *= k;
    Found best;
    if (want == CARD) {
        best = findCard(view, hint);
        if (best.sure < 0.3f && hint.weight > 0.5f) best = {hint.corners, 0.3f, true};  // the person has put the card into the frame
        for (Point2f &p : best.corners) p *= 1 / k;
        return best;
    }
    std::set<std::array<int, 8>> seen;
    auto offer = [&](const Quad &q) {
        std::array<int, 8> key;
        for (int i = 0; i < 4; i++) { key[2 * i] = cvRound(q[i].x / 3); key[2 * i + 1] = cvRound(q[i].y / 3); }
        if (!seen.insert(key).second || !shapeOk(q, view.w, view.h)) return;
        float s = view.score(q) * near(q, hint, float(view.w));
        if (s > best.sure) { best.sure = s; best.corners = q; }
    };
    fromContours(view, offer);
    if (best.sure < 0.86f) fromLines(view, offer);
    Found card = findCard(view, hint);
    if (card.sure > 0.95f * best.sure) best = card;  // 0.85 found no more cards on the test photos and lost two sheets
    for (Point2f &p : best.corners) p *= 1 / k;
    return best;
}

// Moves each side onto the real edge, seen at higher resolution.
Quad refine(const Mat &bgr, const Quad &corners) {
    float k = std::min(1.f, 1600.f / std::max(bgr.cols, bgr.rows));
    Mat g;
    cv::resize(bgr, g, {}, k, k, cv::INTER_AREA);
    cv::cvtColor(g, g, cv::COLOR_BGR2Lab);
    cv::GaussianBlur(g, g, {0, 0}, 1.5);
    Quad p = corners;
    for (Point2f &x : p) x *= k;
    Point2f c = center(p);
    std::vector<std::pair<Point2f, Point2f>> sides;
    constexpr int R = 14, N = 60;
    for (int i = 0; i < 4; i++) {
        Point2f a = p[i], d = p[(i + 1) % 4] - a;
        float L = len(d);
        Point2f along = d / L, n(-along.y, along.x);
        if (dot(c - a, n) < 0) n = -n;
        std::vector<Point2f> on;  // x along the side, y away from it
        for (int s = 0; s < N; s++) {
            Point2f base = a + d * (0.06f + 0.88f * s / (N - 1));
            cv::Vec3b row[2 * R + 1];
            for (int o = -R; o <= R; o++) {
                int x = std::clamp(cvRound(base.x + n.x * o), 0, g.cols - 1), y = std::clamp(cvRound(base.y + n.y * o), 0, g.rows - 1);
                row[o + R] = g.at<cv::Vec3b>(y, x);
            }
            float best = 14, sum = 0, weight = 0;
            int at = -1;
            float step[2 * R + 1] = {};
            for (int o = 0; o + 3 <= 2 * R; o++) {
                auto &u = row[o], &v = row[o + 3];
                step[o] = std::abs(float(v[0]) - u[0]) + 1.5f * std::abs(float(v[1]) - u[1]) + 1.5f * std::abs(float(v[2]) - u[2]);
                if (step[o] > best) { best = step[o]; at = o; }
            }
            if (at < 0) continue;
            for (int o = std::max(0, at - 1); o <= std::min(2 * R - 3, at + 1); o++) { sum += step[o] * o; weight += step[o]; }
            Point2f e = base + n * (sum / weight - R + 1.5f) - a;
            on.push_back({dot(e, along), dot(e, n)});
        }
        if (on.size() < 18) { sides.push_back({a, along}); continue; }
        std::vector<char> keep(on.size(), 1);
        double m = 0, b = 0;
        for (int round = 0; round < 5; round++) {
            double sx = 0, sy = 0, sxx = 0, sxy = 0, count = 0;
            for (size_t j = 0; j < on.size(); j++) if (keep[j]) { sx += on[j].x; sy += on[j].y; sxx += on[j].x * on[j].x; sxy += on[j].x * on[j].y; count++; }
            double det = count * sxx - sx * sx;
            if (count < 6 || std::abs(det) < 1e-6) break;
            m = (count * sxy - sx * sy) / det;
            b = (sy - m * sx) / count;
            std::vector<float> off;
            for (Point2f &o : on) off.push_back(std::abs(o.y - float(m * o.x + b)));
            float limit = std::max(1.2f, 2.2f * middle(off));
            for (size_t j = 0; j < on.size(); j++) keep[j] = off[j] < limit;
        }
        Point2f turned = along + n * float(m);
        sides.push_back({a + n * float(b), turned / len(turned)});
    }
    Quad out(4);
    for (int i = 0; i < 4; i++) {
        auto [a, d] = sides[(i + 3) % 4];
        auto [b, e] = sides[i];
        float det = -d.x * e.y + e.x * d.y;
        Point2f w = b - a, x = p[i];
        if (std::abs(det) > 0.2f) x = a + d * ((-w.x * e.y + e.x * w.y) / det);
        out[i] = (len(x - p[i]) < 34 ? x : p[i]) / k;
    }
    return out;
}

bool isCard(const Quad &q, cv::Size photo) {
    float r = trueShape(q, float(photo.width), float(photo.height)).ratio;
    return r > 1.49f && r < 1.74f;
}

Mat straighten(const Mat &bgr, const Quad &q, Shape shape) {
    float w = std::max(len(q[1] - q[0]), len(q[2] - q[3])), h = std::max(len(q[3] - q[0]), len(q[2] - q[1]));
    // Seen from the side a lying card looks taller than wide. The real shape comes from the corners, not from their distance.
    True t = trueShape(q, float(bgr.cols), float(bgr.rows));
    float aspect = t.aspect > 0.2f && t.aspect < 5 && t.skew < 0.35f ? t.aspect : w / h;
    if (shape == CARD) {
        aspect = aspect >= 1 ? CARD_RATIO : 1 / CARD_RATIO;
    } else {
        float tall = std::max(aspect, 1 / aspect), sheet = tall > 1.32f && tall < 1.5f ? 297 / 210.f : tall > 1.25f && tall <= 1.32f ? 279.4f / 215.9f : tall;  // A4 and Letter
        aspect = aspect >= 1 ? sheet : 1 / sheet;
    }
    if (w / h < aspect) w = h * aspect; else h = w / aspect;
    if (shape == CARD) {
        float side = std::max(w, h), k = std::clamp(side, 1400.f, 2600.f) / side;
        w *= k;
        h *= k;
    }
    int W = std::max(16, cvRound(w)), H = std::max(16, cvRound(h));
    float in = std::max(W, H) * 0.0015f;  // a hair inside, so no table shows at the edge
    Quad to = {{-in, -in}, {W + in, -in}, {W + in, H + in}, {-in, H + in}};
    Mat out;
    cv::warpPerspective(bgr, out, cv::getPerspectiveTransform(q, to), {W, H}, cv::INTER_CUBIC, cv::BORDER_REPLICATE);
    return out;
}

Mat clean(const Mat &bgr, Look look, Shape shape) {
    switch (look) {
        case AUTO: return clear(bgr, shape);
        case GREY: { Mat g; cv::cvtColor(clear(bgr, shape), g, cv::COLOR_BGR2GRAY); return g; }
        case INK: return ink(bgr);
        default: return bgr;
    }
}
}  // namespace scan
