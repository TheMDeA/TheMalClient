# MyAL v1.3.6
- Fixed upcoming episode countdowns across Airing Schedule, Detail, and My List with a shared JST-aware countdown engine
- Fixed countdown timers failing to update on Schedule and My List, and switched Detail countdowns to tick live every second (showing seconds when under 1 hour)
- Fixed Airing Schedule showing already-finished seasonal shows with blank `"Ep in ..."` labels (finished shows are now filtered out, and unknown episode numbers display `"Next ep in ..."`)
- Fixed airing-day off-by-one episode numbers (including finale day before broadcast time), fixed My List showing the previous episode next to the countdown, and enabled premiere countdowns for upcoming (`not_yet_aired`) anime on Detail
