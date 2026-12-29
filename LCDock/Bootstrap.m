#import <Foundation/Foundation.h>

extern void LCDockStart(void);

__attribute__((constructor))
static void LCDockConstructor(void) {
    // The host has not necessarily built its UI yet. Entry.swift
    // hops to main and waits for the first usable window scene.
    LCDockStart();
}
