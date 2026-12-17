#ifndef RUNNER_OCR_BRIDGE_H_
#define RUNNER_OCR_BRIDGE_H_

#include <windows.h>

#include <flutter/binary_messenger.h>

#include <memory>

// Channel "aura/ocr": reads the text in an image (a screenshot) with the
// Windows OCR engine, offline, in the user's languages.
//
// "start" {png} queues the image and returns a job id at once; "result"
// {id} returns null while the job runs, then {text, lines, language}.
// The recognition runs on a worker thread, never on the UI thread.
class OcrBridge {
 public:
  // [window] is Aura's own window: "hide" {on} keeps it out of screen
  // captures (it stays visible to the user), so a screenshot shows what
  // is behind it.
  OcrBridge(flutter::BinaryMessenger* messenger, HWND window);
  ~OcrBridge();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_OCR_BRIDGE_H_
