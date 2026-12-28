#pragma once
#include <opencv2/core.hpp>
#include <vector>

// Finds a sheet of paper, straightens it and cleans it. No other program and no network is involved.
namespace scan {

struct Found {
    std::vector<cv::Point2f> corners;  // top left, top right, bottom right, bottom left
    float sure = 0;                    // 0 to 1
    bool card = false;                 // found by looking for a card
};

enum Look { ORIGINAL = 0, AUTO = 1, GREY = 2, INK = 3 };
enum Shape { PAPER = 0, CARD = 1 };  // PAPER also finds cards

// Where the corners are expected: the frame on the screen, or what the running picture showed a moment ago.
struct Hint {
    std::vector<cv::Point2f> corners;
    float weight = 0;   // 0 is no matter, 1 is nowhere else
    float reach = 0.1f; // how far away is still near, as a part of the width
};

Found find(const cv::Mat &bgr, Shape want = PAPER, Hint hint = {});
bool isCard(const std::vector<cv::Point2f> &corners, cv::Size photo);
std::vector<cv::Point2f> refine(const cv::Mat &bgr, const std::vector<cv::Point2f> &corners);
cv::Mat straighten(const cv::Mat &bgr, const std::vector<cv::Point2f> &corners, Shape shape = PAPER);
cv::Mat clean(const cv::Mat &bgr, Look look, Shape shape = PAPER);
}
