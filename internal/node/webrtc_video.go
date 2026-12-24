package node

import (
	"bytes"
	"context"
	"fmt"
	"log"
	"os/exec"
	"regexp"
	"runtime"
	"strings"
	"time"

	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

// startWebRTCVideo runs the platform screen encoder and feeds H.264 access
// units into a Pion video track. On macOS the encoder is Apple VideoToolbox
// (h264_videotoolbox) fed by AVFoundation screen capture; frames never pass
// through JPEG on this path.
func (a *Node) startWebRTCVideo(ctx context.Context, sessionID string, track *webrtc.TrackLocalStaticSample) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		log.Printf("[webrtc-video] ffmpeg unavailable: %v", err)
		_ = a.sendScreenMediaError(sessionID, "ffmpeg is unavailable for H264 capture")
		return
	}
	fps := 30
	if a.cfg.VideoFPS > 0 {
		fps = a.cfg.VideoFPS
	}
	width := a.cfg.VideoWidth
	if width <= 0 {
		width = 1440
	}
	bitrate := a.cfg.VideoBitrate
	if bitrate <= 0 {
		bitrate = 6_000_000
	}
	var args []string
	switch runtime.GOOS {
	case "darwin":
		device := a.videoDeviceArg(ffmpeg)
		args = []string{
			"-hide_banner", "-loglevel", "error",
			"-f", "avfoundation", "-framerate", fmt.Sprint(fps), "-capture_cursor", "1", "-pixel_format", "nv12",
			"-i", device,
			"-vf", fmt.Sprintf("scale=%d:-2", width),
			"-c:v", "h264_videotoolbox", "-realtime", "1", "-allow_sw", "1",
			"-b:v", fmt.Sprint(bitrate), "-g", fmt.Sprint(fps * 2), "-bf", "0",
			"-bsf:v", "h264_metadata=aud=insert",
			"-f", "h264", "pipe:1",
		}
	case "linux":
		display := a.cfg.VideoDevice
		if display == "" {
			display = ":0.0"
		}
		args = []string{
			"-hide_banner", "-loglevel", "error",
			"-f", "x11grab", "-framerate", fmt.Sprint(fps), "-video_size", a.cfg.VideoDeviceSize,
			"-i", display,
			"-vf", fmt.Sprintf("scale=%d:-2", width),
			"-c:v", "libx264", "-preset", "veryfast", "-tune", "zerolatency",
			"-b:v", fmt.Sprint(bitrate), "-g", fmt.Sprint(fps * 2), "-bf", "0",
			"-bsf:v", "h264_metadata=aud=insert",
			"-f", "h264", "pipe:1",
		}
	default:
		log.Printf("[webrtc-video] unsupported OS %s for H264 screen capture", runtime.GOOS)
		_ = a.sendScreenMediaError(sessionID, "H264 WebRTC capture is not implemented on this OS yet")
		return
	}
	// Keep x11grab happy when the configured video size is empty.
	if runtime.GOOS == "linux" && a.cfg.VideoDeviceSize == "" {
		args = append([]string(nil), args...)
		for i := range args {
			if args[i] == "-video_size" && i+1 < len(args) {
				args[i+1] = "1920x1080"
			}
		}
	}
	cmd := exec.CommandContext(ctx, ffmpeg, args...)
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = a.sendScreenMediaError(sessionID, "ffmpeg stdout: "+err.Error())
		return
	}
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Start(); err != nil {
		_ = a.sendScreenMediaError(sessionID, "ffmpeg start: "+err.Error())
		return
	}
	go func() {
		if err := cmd.Wait(); err != nil && ctx.Err() == nil {
			log.Printf("[webrtc-video] ffmpeg ended: %v stderr=%s", err, strings.TrimSpace(stderr.String()))
		}
	}()
	go func() {
		buf := make([]byte, 256*1024)
		pending := make([]byte, 0, 512*1024)
		duration := time.Second / time.Duration(fps)
		emit := func(unit []byte) {
			if len(unit) == 0 {
				return
			}
			if err := track.WriteSample(media.Sample{Data: append([]byte(nil), unit...), Duration: duration}); err != nil && ctx.Err() == nil {
				log.Printf("[webrtc-video] write sample: %v", err)
			}
		}
		for {
			n, err := stdout.Read(buf)
			if n > 0 {
				pending = append(pending, buf[:n]...)
				for {
					first := nextAUD(pending, 0)
					if first < 0 {
						break
					}
					second := nextAUD(pending, first+3)
					if second < 0 {
						break
					}
					emit(pending[first:second])
					pending = append(pending[:0], pending[second:]...)
				}
			}
			if err != nil {
				if first := nextAUD(pending, 0); first >= 0 {
					emit(pending[first:])
				}
				return
			}
		}
	}()
}

func nextAUD(data []byte, from int) int {
	for i := from; i+4 < len(data); i++ {
		if data[i] != 0 || data[i+1] != 0 {
			continue
		}
		if data[i+2] == 1 && data[i+3]&0x1f == 9 {
			return i
		}
		if data[i+2] == 0 && data[i+3] == 1 && i+4 < len(data) && data[i+4]&0x1f == 9 {
			return i
		}
	}
	return -1
}

var captureScreenRE = regexp.MustCompile(`\[(\d+)\]\s+Capture screen 0`)

func (a *Node) videoDeviceArg(ffmpeg string) string {
	if strings.TrimSpace(a.cfg.VideoDevice) != "" {
		return a.cfg.VideoDevice
	}
	if out, err := exec.Command(ffmpeg, "-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", "").CombinedOutput(); err == nil || len(out) > 0 {
		if m := captureScreenRE.FindSubmatch(out); len(m) == 2 {
			return string(m[1]) + ":none"
		}
	}
	return "1:none"
}
