# app

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Background task cleanup

For a succeeded, failed, or cancelled task, swipe physically left to hide it
and recover it via the room’s hidden-task count. Swipe right to clear it from
this device only; this does not delete the task or chat history. Each clear
has its own undo action and deadline. The **Task clear undo duration** setting
allows 0, 1, 3, 5, or 10 seconds (default 5); 0 disables this undo, and a change
only applies to future clears. Pending undo actions are not saved across app
restarts or chat page disposal.

The local store shares a 256-record limit across peers and rooms, keyed by
peer, room, and task ID. Terminal tasks observed for over 24 hours auto-hide
and remain recoverable. Records age out after 24 hours absent from observed
room snapshots, and capacity pressure evicts least-recently-observed records.
A replay after eviction can show that task again. The in-page undo list is
also capped at 256 entries.
