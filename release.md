# MyAL v1.3.3
- In-app browser for News: tapping news on Home or News now opens articles inside the in-app browser (Chrome Custom Tabs) with Android 11+ manifest support
- Performance: shared single animation controller for loading skeletons (no `Opacity` layer overhead), sized poster image memory cache to display dimensions, switched detail/search family providers to `autoDispose`, removed scroll stagger lag on list entrances, added 30s APK stream timeout, and enabled Android R8 shrinking on release builds
- UI/UX: fixed layout overflows on Detail More Info, Statistics, Edit Entry Dates & Priority, PosterCard badges, PosterRail under large font scales, Schedule cards, and Login screen in landscape
- UI/UX: fixed FAB overlapping bottom items across all 7 Detail tabs, unified My List stepper order (`[-]` left, `[+]` right), added AppBar & Done button when opening Appearance from Settings, and enabled tap tooltips in the filter sheet
- Maintenance: removed unused `crypto` dependency and expanded automated test coverage
