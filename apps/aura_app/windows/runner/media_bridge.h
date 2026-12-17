#ifndef RUNNER_MEDIA_BRIDGE_H_
#define RUNNER_MEDIA_BRIDGE_H_

#include <flutter/binary_messenger.h>

#include <memory>

// Channel "aura/media": what every player on the PC is playing (Windows
// media sessions: Spotify, browsers, Media Player...), their controls, and
// the loudness of what the PC plays in bands, for the visualizer.
//
// All Windows calls run on worker threads; the channel handlers only read
// the latest snapshot or queue a command, so the UI never waits.
class MediaBridge {
 public:
  explicit MediaBridge(flutter::BinaryMessenger* messenger);
  ~MediaBridge();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_MEDIA_BRIDGE_H_
