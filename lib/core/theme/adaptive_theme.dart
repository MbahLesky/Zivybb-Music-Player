import 'package:flutter/material.dart';

/// Computes the time-of-day-based [ThemeMode] for adaptive dark mode
/// (SRS F-3.4). Dark from 7pm to 6am, light otherwise.
ThemeMode adaptiveThemeModeFor(DateTime now) {
  final isNight = now.hour >= 19 || now.hour < 6;
  return isNight ? ThemeMode.dark : ThemeMode.light;
}

/// Duration until the next 6:00 AM or 7:00 PM theme transition boundary after
/// [now] (with a 1-second buffer so the boundary has definitely been crossed).
Duration durationUntilNextAdaptiveThemeBoundary(DateTime now) {
  final DateTime nextBoundary;
  if (now.hour < 6) {
    nextBoundary = DateTime(now.year, now.month, now.day, 6);
  } else if (now.hour < 19) {
    nextBoundary = DateTime(now.year, now.month, now.day, 19);
  } else {
    nextBoundary = DateTime(now.year, now.month, now.day + 1, 6);
  }
  return nextBoundary.difference(now) + const Duration(seconds: 1);
}
