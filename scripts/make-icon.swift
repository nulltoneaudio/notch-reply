#!/usr/bin/env swift
// Turns a square source render into a macOS app icon: crop to the subject,
// fill the frame, and mask to a rounded square with the standard outer margin.
//
//     swift scripts/make-icon.swift Packaging/icon-source.png Packaging/icon-1024.png

import AppKit

let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("usage: make-icon.swift in.png out.png\n".utf8))
    exit(2)
}

let side: CGFloat = 1024
// The render leaves empty space above and below the robot; take the middle band
// so the subject fills the tile instead of floating in it. Rect is top-left
// based, converted to the bottom-left origin `from:` wants below.
let cropTopLeft = NSRect(x: 100, y: 40, width: 824, height: 700)
let sourceHeight = source.size.height
let crop = NSRect(
    x: cropTopLeft.minX,
    y: sourceHeight - cropTopLeft.maxY,
    width: cropTopLeft.width,
    height: cropTopLeft.height
)

// Fill by height, then centre horizontally: the subject is wider than tall.
let scale = side / crop.height
let drawWidth = crop.width * scale

let output = NSImage(size: NSSize(width: side, height: side))
output.lockFocus()
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: side, height: side).fill()

// macOS icons sit inside a rounded square with a margin; everything outside it
// stays transparent.
let margin: CGFloat = side * 0.055
let tile = NSRect(x: margin, y: margin, width: side - margin * 2, height: side - margin * 2)
NSBezierPath(roundedRect: tile, xRadius: side * 0.19, yRadius: side * 0.19).addClip()
source.draw(
    in: NSRect(x: (side - drawWidth) / 2, y: 0, width: drawWidth, height: side),
    from: crop,
    operation: .sourceOver,
    fraction: 1
)
output.unlockFocus()

guard let tiff = output.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    exit(1)
}
do {
    try png.write(to: URL(fileURLWithPath: args[2]))
} catch {
    FileHandle.standardError.write(Data("write failed: \(error)\n".utf8))
    exit(1)
}
