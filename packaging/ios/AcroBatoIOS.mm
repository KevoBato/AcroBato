// See AcroBatoIOS.h
#import <UIKit/UIKit.h>
#import <SDL.h>
#import <SDL_syswm.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <mach/mach.h>
#include <os/proc.h>
#include <sys/utsname.h>
#include "AcroBatoIOS.h"

// LiveContainer's own classes: present only when AcroBato runs inside it
@interface NSObject (AcroBatoLiveContainer)
+ (NSURL*)appGroupPath;
+ (NSString*)lcAppUrlScheme;
@end

namespace
{
	std::atomic<bool> background{false};
	float touchScale = 1.0f;
	int touchLeft = 0;

	NSString* documents()
	{
		return [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
	}

	bool inLiveContainer()
	{
		return getenv("LC_HOME_PATH") != nullptr;
	}

	// Called straight from iOS's notifications, before SDL's normal event queue
	int onAppEvent(void*, SDL_Event* event)
	{
		switch (event->type)
		{
		case SDL_APP_WILLENTERBACKGROUND:
			background = true;
			AcroBatoIOS::step("background");
			break;
		case SDL_APP_DIDENTERFOREGROUND:
			background = false;
			AcroBatoIOS::step("foreground");
			break;
		case SDL_APP_LOWMEMORY:
			AcroBatoIOS::step("iOS says memory is low");
			break;
		default:
			break;
		}
		return 1;
	}

	void onTerminate()
	{
		if (auto e = std::current_exception())
		{
			try { std::rethrow_exception(e); }
			catch (const std::exception& ex) { AcroBatoIOS::step(std::string("CRASH, uncaught exception: ") + ex.what()); }
			catch (...) { AcroBatoIOS::step("CRASH, uncaught exception"); }
		}
		else
			AcroBatoIOS::step("CRASH, terminate");
		abort();
	}

	UIViewController* topController()
	{
		for (UIScene* scene in UIApplication.sharedApplication.connectedScenes)
			if ([scene isKindOfClass:UIWindowScene.class])
				for (UIWindow* window in ((UIWindowScene*)scene).windows)
					if (window.isKeyWindow || ((UIWindowScene*)scene).windows.count == 1)
					{
						UIViewController* vc = window.rootViewController;
						while (vc.presentedViewController) vc = vc.presentedViewController;
						return vc;
					}
		return nil;
	}

	void message(NSString* title, NSString* text)
	{
		dispatch_async(dispatch_get_main_queue(), ^{
			UIAlertController* alert = [UIAlertController alertControllerWithTitle:title message:text
				preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
			[topController() presentViewController:alert animated:YES completion:nil];
		});
	}

	NSString* escape(NSString* s)
	{
		// everything outside this set is escaped, so names with & + # ? stay whole
		NSCharacterSet* ok = [NSCharacterSet characterSetWithCharactersInString:
			@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/"];
		return [s stringByAddingPercentEncodingWithAllowedCharacters:ok];
	}

	// Folder name of an app inside LiveContainer (its links use that name), or nil
	NSString* findInLiveContainer(NSString* executable)
	{
		NSMutableArray<NSString*>* roots = [NSMutableArray array];
		[roots addObject:[@(getenv("LC_HOME_PATH")) stringByAppendingPathComponent:@"Documents/Applications"]];
		Class shared = NSClassFromString(@"LCSharedUtils");
		if ([shared respondsToSelector:@selector(appGroupPath)])
			if (NSString* group = [shared appGroupPath].path)
				[roots addObject:[group stringByAppendingPathComponent:@"LiveContainer/Applications"]];

		for (NSString* root in roots)
			for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil])
			{
				NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:
					[NSString stringWithFormat:@"%@/%@/Info.plist", root, name]];
				if ([[info[@"CFBundleExecutable"] description] caseInsensitiveCompare:executable] == NSOrderedSame && info)
					return name;
			}
		return nil;
	}
}

namespace AcroBatoIOS
{
	void step(const std::string& text)
	{
		// stderr is the start-up log (prepare()); unbuffered, so the last line survives a crash
		fprintf(stderr, "[AcroBato %7.2fs, %zu MB free] %s\n", SDL_GetTicks() / 1000.0,
			(size_t)(os_proc_available_memory() >> 20), text.c_str());
	}

	void prepare()
	{
		@autoreleasepool
		{
			NSFileManager* fm = NSFileManager.defaultManager;
			NSString* docs = documents();
			NSString* share = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"share"];

			for (NSString* dir in @[@"roms", @"bios", @"saves", @"screenshots", @"themes", @"decorations", @"music",
			                        @"system/logs", @"system/configs/emulationstation/tmp"])
				[fm createDirectoryAtPath:[docs stringByAppendingPathComponent:dir] withIntermediateDirectories:YES
					attributes:nil error:nil];

			// Start-up log: Documents/acrobato.log, the run before it in acrobato.old.log
			NSString* log = [docs stringByAppendingPathComponent:@"acrobato.log"];
			NSString* old = [docs stringByAppendingPathComponent:@"acrobato.old.log"];
			[fm removeItemAtPath:old error:nil];
			[fm moveItemAtPath:log toPath:old error:nil];
			freopen(log.fileSystemRepresentation, "w", stderr);
			setvbuf(stderr, nullptr, _IONBF, 0);
			std::set_terminate(onTerminate);

			struct utsname machine;
			uname(&machine);
			step(std::string("AcroBato on ") + machine.machine + ", iOS " + UIDevice.currentDevice.systemVersion.UTF8String
				+ (inLiveContainer() ? ", inside LiveContainer" : ", as its own app"));
			step(std::string("games: ") + docs.UTF8String + "/roms");

			// one folder per system
			NSString* list = [NSString stringWithContentsOfFile:[share stringByAppendingPathComponent:@"systems.txt"]
				encoding:NSUTF8StringEncoding error:nil];
			for (NSString* name in [list componentsSeparatedByString:@"\n"])
				if (name.length)
					[fm createDirectoryAtPath:[docs stringByAppendingFormat:@"/roms/%@", name] withIntermediateDirectories:YES
						attributes:nil error:nil];
			NSString* conf = [docs stringByAppendingPathComponent:@"system/batocera.conf"];
			if (![fm fileExistsAtPath:conf])
				[@"# AcroBato settings\n" writeToFile:conf atomically:YES encoding:NSUTF8StringEncoding error:nil];

			// These paths change after updates and re-signing, so they are never stored
			setenv("ES_USERDATA", docs.fileSystemRepresentation, 1);
			setenv("ES_SHARE", share.fileSystemRepresentation, 1);
			chdir(docs.fileSystemRepresentation);

			SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
			SDL_SetHint(SDL_HINT_ACCELEROMETER_AS_JOYSTICK, "0"); // else tilting the phone moves the menus
			SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_STEAM, "0"); // would ask for Bluetooth access at start
			SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
			SDL_SetEventFilter(onAppEvent, nullptr);
			if (![fm fileExistsAtPath:[share stringByAppendingPathComponent:@"emulationstation/es_systems.cfg"]])
				step("PROBLEM: es_systems.cfg is missing from the app");
		}
	}

	Screen screen(SDL_Window* window, bool waitForLandscape)
	{
		int w = 0, h = 0;
		SDL_GetWindowSize(window, &w, &h);
		// iOS turns the screen a moment after the window appears
		for (int i = 0; waitForLandscape && w < h && i < 100; i++)
		{
			SDL_PumpEvents();
			SDL_Delay(10);
			SDL_GetWindowSize(window, &w, &h);
		}

		SDL_SysWMinfo wm;
		SDL_VERSION(&wm.version);
		UIWindow* ui = SDL_GetWindowWMInfo(window, &wm) ? wm.info.uikit.window : nil;
		float scale = ui ? ui.screen.nativeScale : 1.0f;
		UIEdgeInsets safe = ui ? ui.safeAreaInsets : UIEdgeInsetsZero;
		Screen s = { (int)(w * scale + 0.5f), (int)(h * scale + 0.5f), 0, 0, scale };
		if (w > h)
		{
			s.left = (int)(safe.left * scale + 0.5f);
			s.right = (int)(safe.right * scale + 0.5f);
		}
		touchScale = scale;
		touchLeft = s.left;
		char text[160];
		snprintf(text, sizeof(text), "screen %dx%d points, %dx%d pixels, notch %d + %d%s", w, h, s.width, s.height, s.left,
			s.right, w < h ? " (PROBLEM: still upright)" : "");
		step(text);
		return s;
	}

	void toPixels(int& x, int& y)
	{
		x = (int)(x * touchScale) - touchLeft;
		y = (int)(y * touchScale);
	}

	bool inBackground() { return background; }

	void waitForForeground()
	{
		while (background)
		{
			SDL_PumpEvents();
			SDL_Delay(50);
		}
	}

	std::string certificates()
	{
		static const std::string path = std::string(getenv("ES_SHARE") ? getenv("ES_SHARE") : "") + "/cacert.pem";
		return path;
	}

	bool launchGame(const std::string& system, const std::string& emulator, const std::string& core,
	                const std::string& path, std::string& error)
	{
		@autoreleasepool
		{
			NSString* game = escape(@(path.c_str()));
			NSString *app, *link;
			if (emulator == "libretro")
			{
				app = @"RetroArch";
				// RetroArch replaces ':' with its own app folder; its cores are named fbneo.libretro.framework
				NSString* name = [@(core.c_str()) stringByReplacingOccurrencesOfString:@"_" withString:@"."];
				link = [NSString stringWithFormat:@"retroarch://topshelf?path=%@&core_path=%@", game,
					escape([NSString stringWithFormat:@":/Frameworks/%@.libretro.framework", name])];
			}
			else if (emulator == "ppsspp")
			{
				app = @"PPSSPP";
				if (!inLiveContainer())
				{
					error = "PPSSPP can only open AcroBato's games when both are inside LiveContainer.";
					return false;
				}
				link = [NSString stringWithFormat:@"ppsspp://open?path=%@", game];
			}
			else
			{
				error = "No iPhone app is set up for \"" + system + "\" (" + emulator + ") yet.";
				return false;
			}

			if (inLiveContainer())
			{
				NSString* folder = findInLiveContainer(app);
				if (!folder)
				{
					error = std::string(app.UTF8String) + " is not installed in LiveContainer.";
					return false;
				}
				NSString* scheme = [NSUserDefaults respondsToSelector:@selector(lcAppUrlScheme)]
					? [(id)NSUserDefaults.class lcAppUrlScheme] : nil;
				NSString* packed = [[link dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
				NSCharacterSet* ok = NSCharacterSet.alphanumericCharacterSet; // base64 has + / =
				link = [NSString stringWithFormat:@"%@://livecontainer-launch?bundle-name=%@&open-url=%@",
					scheme.length ? scheme : @"livecontainer", escape(folder),
					[packed stringByAddingPercentEncodingWithAllowedCharacters:ok]];
			}
			else if (emulator == "libretro")
				// Separate apps can't read each other's files: ask for the game by name, from RetroArch's own list
				link = [NSString stringWithFormat:@"retroarch://game/%@", escape(@(path.c_str()).lastPathComponent)];

			step(std::string("launch: ") + link.UTF8String);
			NSURL* url = [NSURL URLWithString:link];
			if (!url)
			{
				error = "This game's name can't be turned into a link.";
				return false;
			}
			[UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL opened) {
				step(opened ? "launch: iOS accepted the link" : "launch: iOS refused the link");
				if (!opened)
					message([app stringByAppendingString:@" did not open"],
						[NSString stringWithFormat:@"Is %@ installed?", app]);
			}];
			return true;
		}
	}
}
