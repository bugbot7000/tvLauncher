import 'package:flauncher/amadi/dock_icon_cache.dart';
/*
 * FLauncher
 * Copyright (C) 2021  Étienne Fesser
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:async';

import 'package:flauncher/database.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/launcher_state.dart';
import 'package:flauncher/providers/network_service.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'amadi/amadi_settings.dart';
import 'amadi/guest_service.dart';
import 'amadi/ticker_service.dart';
import 'amadi/weather_service.dart';
import 'flauncher_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Keep few decoded pictures around (each photo is ~4.4 MB once opened; the TVs have
  // ~440 MB of RAM). Pictures on screen are kept regardless of this limit.
  PaintingBinding.instance.imageCache.maximumSize = 24;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 12 << 20;
  initializeDateFormatting();

  final sharedPreferences = await SharedPreferences.getInstance();
  await DockIconCache.preload(sharedPreferences, kDockSlots.map((s) => s.id));
  final fLauncherChannel = FLauncherChannel();
  final fLauncherDatabase = FLauncherDatabase(connect());

  runApp(MultiProvider(
      providers: [
        ChangeNotifierProvider(
            create: (_) => SettingsService(sharedPreferences),
            lazy: false),
        ChangeNotifierProvider(create: (_) => AmadiSettings(sharedPreferences), lazy: false),
        ChangeNotifierProvider(
            create: (context) => GuestService(Provider.of<AmadiSettings>(context, listen: false)),
            lazy: false),
        ChangeNotifierProvider(
            create: (context) => WeatherService(Provider.of<AmadiSettings>(context, listen: false))),
        ChangeNotifierProvider(
            create: (context) => TickerService(Provider.of<AmadiSettings>(context, listen: false))),
        ChangeNotifierProvider(create: (_) => AppsService(fLauncherChannel, fLauncherDatabase)),
        ChangeNotifierProvider(create: (_) => LauncherState()),
        ChangeNotifierProvider(create: (_) => NetworkService(fLauncherChannel)),
        // Arc Launcher's wallpaper, brightness-schedule and Watch Next services are not
        // started: the Amadi home screen doesn't use them (they woke up every 1-5 minutes).
      ],
      child: FLauncherApp()
    )
  );
}
