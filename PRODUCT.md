# KarlShare

## Platform

adaptive

## What it is

An app that moves files straight from one device to another nearby, at the full
speed of the Wi-Fi between them. No internet, no account, no cable, no size limit.
Android, iPhone, Windows, macOS and Linux all speak the same protocol.

## The mechanism nobody else can claim

A file is cut into 1 MiB blocks. They cross in several streams at once, each is
checked on arrival, and any that are lost are sent again. So a transfer never
starts over, and both screens know exactly which pieces have arrived.

## Who uses it, and where

- A student in a hostel in Kumasi with a cheap Android phone, a 4 GB film, a friend
  on the next bed, and no data bundle to waste. Hands full, screen dimmed, room
  dark or a courtyard in full sun.
- Someone at a desk who wants the photos off a phone and onto the laptop, now.
- Both people are looking at their own screen and at each other. One of them may
  never have seen the app before.

## What they must do

Pick files, pick the person, watch it arrive. Or: be found, say yes, watch it
arrive.

## Must be true

- Nothing arrives without a yes.
- A person can tell in one glance who is on the other end.
- Every failure says what happened and what to do next.
- It stays smooth on a phone with 2 GB of memory while files are moving.
- Everything works with no internet, fonts included.

## Voice

Plain and short. Says what happens. Never "oops", never "peer", "session" or
"socket". Prices, speeds and sizes are real numbers or are not shown.

## Commitments that stay

- The name KarlShare and package id `com.karlshare.karlshare`.
- It comes from Ghana and is not shy about it.
- "Built by Karlson Achegeba" in settings.
