// Cross-platform screen capture helper for WarpMesh nodes on Windows and Linux.
// Captures the primary display, scales/encodes JPEG and writes length-prefixed
// frames to stdout: [uint32 big-endian length][JPEG bytes].
package main

import (
	"bufio"
	"encoding/binary"
	"flag"
	"fmt"
	"image"
	"image/jpeg"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/kbinani/screenshot"
	xdraw "golang.org/x/image/draw"
)

func main() {
	fps := flag.Int("fps", 24, "target FPS")
	width := flag.Int("width", 1440, "maximum output width in pixels")
	quality := flag.Int("quality", 72, "JPEG quality 20-95")
	scale := flag.Float64("scale", 1.0, "initial resolution scale 0.2-1.0")
	flag.Parse()
	if *fps < 1 {
		*fps = 1
	}
	if *fps > 60 {
		*fps = 60
	}
	var mu sync.Mutex
	targetFPS := float64(*fps)
	q := *quality
	sc := *scale
	go func() {
		scanner := bufio.NewScanner(os.Stdin)
		for scanner.Scan() {
			parts := strings.Fields(scanner.Text())
			if len(parts) != 2 {
				continue
			}
			v, err := strconv.ParseFloat(parts[1], 64)
			if err != nil {
				continue
			}
			mu.Lock()
			switch parts[0] {
			case "fps":
				targetFPS = min(max(v, 1), 60)
			case "quality":
				q = int(min(max(v, 0.2), 0.95) * 100)
			case "scale":
				sc = min(max(v, 0.2), 1.0)
			}
			mu.Unlock()
		}
	}()
	if screenshot.NumActiveDisplays() < 1 {
		fmt.Fprintln(os.Stderr, "[warpmesh-capture] no active display")
		os.Exit(1)
	}
	bounds := screenshot.GetDisplayBounds(0)
	out := bufio.NewWriterSize(os.Stdout, 1<<20)
	var last time.Time
	for {
		mu.Lock()
		f := targetFPS
		qual := q
		s := sc
		mu.Unlock()
		interval := time.Duration(float64(time.Second) / f)
		if !last.IsZero() {
			if wait := interval - time.Since(last); wait > 0 {
				time.Sleep(wait)
			}
		}
		last = time.Now()
		img, err := screenshot.CaptureRect(bounds)
		if err != nil {
			fmt.Fprintln(os.Stderr, "[warpmesh-capture] capture failed:", err)
			time.Sleep(200 * time.Millisecond)
			continue
		}
		targetW := int(float64(*width) * s)
		if targetW < 320 {
			targetW = 320
		}
		if targetW > bounds.Dx() {
			targetW = bounds.Dx()
		}
		targetH := img.Bounds().Dy() * targetW / max(img.Bounds().Dx(), 1)
		var frame image.Image = img
		if targetW != img.Bounds().Dx() || targetH != img.Bounds().Dy() {
			dst := image.NewRGBA(image.Rect(0, 0, targetW, targetH))
			xdraw.CatmullRom.Scale(dst, dst.Bounds(), img, img.Bounds(), xdraw.Over, nil)
			frame = dst
		}
		buf := &byteBuffer{}
		if err := jpeg.Encode(buf, frame, &jpeg.Options{Quality: qual}); err != nil {
			fmt.Fprintln(os.Stderr, "[warpmesh-capture] encode failed:", err)
			continue
		}
		var hdr [4]byte
		binary.BigEndian.PutUint32(hdr[:], uint32(len(buf.data)))
		if _, err := out.Write(hdr[:]); err != nil {
			return
		}
		if _, err := out.Write(buf.data); err != nil {
			return
		}
		if err := out.Flush(); err != nil {
			return
		}
	}
}

type byteBuffer struct{ data []byte }

func (b *byteBuffer) Write(p []byte) (int, error) { b.data = append(b.data, p...); return len(p), nil }
