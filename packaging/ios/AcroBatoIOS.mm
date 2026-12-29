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
#include "Bios.h"

// LiveContainer's own classes: present only when AcroBato runs inside it
@interface NSObject (AcroBatoLiveContainer)
+ (NSURL*)appGroupPath;
+ (NSString*)lcAppUrlScheme;
+ (void)setWebPageUrlForNextLaunch:(NSString*)url;
+ (NSArray<NSString*>*)lcUrlSchemes;
+ (BOOL)isLCSchemeInUse:(NSString*)scheme;
+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folder;
+ (BOOL)launchToGuestAppWithURL:(NSURL*)url;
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

	NSArray<NSDictionary*>* catalog(NSString* key)
	{
		NSData* data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle.bundlePath
			stringByAppendingPathComponent:@"share/emulators-ios.json"]];
		NSDictionary* all = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
		return all[key];
	}

	id getJson(NSString* address, NSString** error)
	{
		NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]
			cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
		[request setValue:@"AcroBato" forHTTPHeaderField:@"User-Agent"]; // GitHub refuses requests without one
		__block id result = nil;
		__block NSString* problem = nil;
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		[[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData* data, NSURLResponse* r, NSError* e) {
			NSInteger code = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)r).statusCode : 0;
			if (e)
				problem = e.localizedDescription;
			else if (code == 403 || code == 429)
				problem = @"GitHub allows 60 lookups an hour. Try again later.";
			else if (code != 200)
				problem = [NSString stringWithFormat:@"GitHub answered with error %ld.", (long)code];
			else
				result = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
			dispatch_semaphore_signal(done);
		}] resume];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
		*error = problem;
		return result;
	}

	// Link to the newest .ipa of an entry
	NSString* findIpa(NSDictionary* source, NSString** error)
	{
		if ([source[@"type"] isEqual:@"url"])
			return source[@"url"];
		NSString* wanted = source[@"release"] ?: @"latest";
		bool recent = [wanted isEqual:@"recent"]; // newest first, test versions included
		id found = getJson([NSString stringWithFormat:@"https://api.github.com/repos/%@/releases%@", source[@"repo"],
			recent ? @"?per_page=15" : [@"/" stringByAppendingString:wanted]], error);
		NSArray* releases = [found isKindOfClass:NSArray.class] ? found : found ? @[found] : @[];
		NSRegularExpression* name = [NSRegularExpression regularExpressionWithPattern:source[@"asset"] options:0 error:nil];
		for (NSDictionary* release in releases)
			for (NSDictionary* asset in release[@"assets"])
			{
				NSString* file = asset[@"name"];
				NSString* link = asset[@"browser_download_url"];
				if ([name firstMatchInString:file options:0 range:NSMakeRange(0, file.length)] && [link hasPrefix:@"https://"])
					return link;
			}
		if (!*error)
			*error = @"No iPhone version was found in the project's releases.";
		return nil;
	}

	// LiveContainer's own link name (a second copy of it has another one)
	NSString* liveContainerScheme()
	{
		NSString* name = nil;
		if ([NSUserDefaults respondsToSelector:@selector(lcAppUrlScheme)])
			name = [(id)NSUserDefaults.class lcAppUrlScheme];
		return name.length ? name : @"livecontainer";
	}

	// LiveContainer installs only from its own screen. It opens a saved address when it starts, and an
	// itms-services one (Apple's format for "install this .ipa") starts a download. LiveContainer 3.7+.
	bool leaveInstallForLiveContainer(NSString* ipa)
	{
		Class shared = NSClassFromString(@"LCSharedUtils");
		if (![shared respondsToSelector:@selector(setWebPageUrlForNextLaunch:)])
			return false;
		NSURL* file = [NSURL fileURLWithPath:[documents() stringByAppendingPathComponent:@"system/install.plist"]];
		NSDictionary* manifest = @{ @"items": @[ @{ @"assets": @[ @{ @"kind": @"software-package", @"url": ipa } ] } ] };
		if (![manifest writeToURL:file error:nil])
			return false;
		[shared setWebPageUrlForNextLaunch:[@"itms-services://?action=download-manifest&url="
			stringByAppendingString:escape(file.absoluteString)]];
		return true;
	}

	// "Shared apps" live in a folder that every LiveContainer on the phone can use
	bool isShared(NSString* path)
	{
		return [path containsString:@"/Shared/AppGroup/"];
	}

	// Folder of an app inside LiveContainer (its links use the folder's name), or nil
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
				NSString* folder = [root stringByAppendingPathComponent:name];
				NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"Info.plist"]];
				if ([[info[@"CFBundleExecutable"] description] caseInsensitiveCompare:executable] == NSOrderedSame && info)
					return folder;
			}
		return nil;
	}

	// RetroArch looks for BIOS files only in its own folder, which AcroBato can reach inside LiveContainer
	void giveBiosToRetroArch(NSString* appFolder)
	{
		using AcroBatoIOS::step;
		// <root>/Applications/<app> keeps its files in <root>/Data/Application/<LCDataUUID>
		NSString* data = [NSDictionary dictionaryWithContentsOfFile:
			[appFolder stringByAppendingPathComponent:@"LCAppInfo.plist"]][@"LCDataUUID"];
		NSString* root = appFolder.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
		NSString* folder = data.length ? [root stringByAppendingFormat:@"/Data/Application/%@", data] : nil;
		if (!folder || ![NSFileManager.defaultManager fileExistsAtPath:folder])
		{
			step("bios: RetroArch has no data folder yet; it gets one when it first opens");
			return;
		}
		std::vector<std::string> errors;
		auto to = Bios::systemFolder(folder.fileSystemRepresentation);
		for (auto& name : Bios::copyMissing([documents() stringByAppendingPathComponent:@"bios"].fileSystemRepresentation, to, errors))
			step("bios: copied " + name);
		for (auto& error : errors)
			step("bios: PROBLEM, " + error);
	}

	bool inUse(NSString* scheme)
	{
		Class shared = NSClassFromString(@"LCSharedUtils");
		return [shared respondsToSelector:@selector(isLCSchemeInUse:)] && [shared isLCSchemeInUse:scheme];
	}

	// Another LiveContainer (LiveContainer2, 3) that can run an app while AcroBato stays open, or nil.
	// Best is the one already running the app, then a free one, then any.
	NSString* otherLiveContainer(NSString* appFolder)
	{
		Class shared = NSClassFromString(@"LCSharedUtils");
		if (![shared respondsToSelector:@selector(lcUrlSchemes)])
			return nil;
		NSString* data = [NSDictionary dictionaryWithContentsOfFile:
			[appFolder stringByAppendingPathComponent:@"LCAppInfo.plist"]][@"LCDataUUID"];
		NSString* running = nil;
		if (data && [shared respondsToSelector:@selector(getContainerUsingLCSchemeWithFolderName:)])
			running = [shared getContainerUsingLCSchemeWithFolderName:data];
		if ([running hasSuffix:@".liveprocess"])
			running = running.stringByDeletingPathExtension;
		NSString *free = nil, *any = nil;
		for (NSString* scheme in [shared lcUrlSchemes])
		{
			if ([scheme isEqualToString:liveContainerScheme()]
				|| ![UIApplication.sharedApplication canOpenURL:[NSURL URLWithString:[scheme stringByAppendingString:@"://"]]])
				continue;
			if ([scheme isEqualToString:running])
				return scheme;
			if (!free && !inUse(scheme))
				free = scheme;
			if (!any)
				any = scheme;
		}
		return free ?: any;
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

	// Kept up to date by iOS (prepare). SDL_GetPowerInfo won't do: it stops the tracking after 3 seconds without a
	// question, and the first answer after that is always "unknown"
	static std::atomic<int> batteryPercent{-1};
	static std::atomic<bool> batteryCharging{false};

	static void readBattery()
	{
		UIDevice* device = UIDevice.currentDevice;
		float level = device.batteryLevel;
		int percent = level < 0 ? -1 : (int)(level * 100 + 0.5f);
		if (batteryPercent < 0 && percent >= 0)
			step("battery: " + std::to_string(percent) + "%");
		batteryPercent = percent;
		batteryCharging = device.batteryState == UIDeviceBatteryStateCharging || device.batteryState == UIDeviceBatteryStateFull;
	}

	int battery(bool& charging)
	{
		charging = batteryCharging;
		return batteryPercent;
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

			UIDevice.currentDevice.batteryMonitoringEnabled = YES;
			for (NSString* name in @[UIDeviceBatteryLevelDidChangeNotification, UIDeviceBatteryStateDidChangeNotification,
			                         UIApplicationDidBecomeActiveNotification])
				[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
					usingBlock:^(NSNotification*) { readBattery(); }];
			readBattery();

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

	bool phone()
	{
		static const bool yes = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
		return yes;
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

	int fetch(const std::string& url, std::string* body)
	{
		@autoreleasepool
		{
			NSURL* address = [NSURL URLWithString:@(url.c_str())];
			if (!address)
				return 0;
			NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:address
				cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
			[request setValue:@"AcroBato-scraper/1.0" forHTTPHeaderField:@"User-Agent"];
			if (!body)
				request.HTTPMethod = @"HEAD";
			__block int status = 0;
			__block NSData* received = nil;
			dispatch_semaphore_t done = dispatch_semaphore_create(0);
			[[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData* data, NSURLResponse* r, NSError* e) {
				if (!e && [r isKindOfClass:NSHTTPURLResponse.class])
					status = (int)((NSHTTPURLResponse*)r).statusCode;
				received = data;
				dispatch_semaphore_signal(done);
			}] resume];
			dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
			if (status != 200)
				step("web: " + std::to_string(status) + " from " + url);
			if (body && received)
				body->assign((const char*)received.bytes, received.length);
			return status;
		}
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
					if (![liveContainerScheme() isEqualToString:@"livecontainer"])
						error = std::string(app.UTF8String) + " was not found. If it is installed, open the first LiveContainer, hold "
							"its icon, open its settings and choose \"Convert to Shared App\".";
					return false;
				}
				if (emulator == "libretro")
					giveBiosToRetroArch(folder);
				NSString* scheme = liveContainerScheme();
				NSString* other = isShared(folder) ? otherLiveContainer(folder) : nil;
				bool readable = isShared(@(path.c_str())); // by another LiveContainer
				if (other && readable)
					scheme = other; // straight to it: LiveContainer itself would drop the game if the emulator is already open
				NSString* packed = [[link dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
				NSCharacterSet* ok = NSCharacterSet.alphanumericCharacterSet; // base64 has + / =
				link = [NSString stringWithFormat:@"%@://livecontainer-launch?bundle-name=%@&open-url=%@",
					scheme, escape(folder.lastPathComponent),
					[packed stringByAddingPercentEncodingWithAllowedCharacters:ok]];
				Class shared = NSClassFromString(@"LCSharedUtils");
				if (other && !readable && [shared respondsToSelector:@selector(launchToGuestAppWithURL:)])
				{
					// LiveContainer would pick the other one, which can't read AcroBato's games: stay in this one
					step(std::string("launch, AcroBato is not a shared app: ") + link.UTF8String);
					[shared launchToGuestAppWithURL:[NSURL URLWithString:link]];
					return true;
				}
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

	std::vector<App> apps()
	{
		std::vector<App> list;
		@autoreleasepool
		{
			for (NSDictionary* e in catalog(@"emulators"))
			{
				if (inLiveContainer() && [e[@"id"] isEqual:@"livecontainer"])
					continue;
				NSString* repo = e[@"source"][@"repo"];
				NSString* page = repo ? [@"https://github.com/" stringByAppendingString:repo] : e[@"source"][@"url"];
				bool installed = inLiveContainer() && e[@"app"] && findInLiveContainer(e[@"app"]);
				list.push_back({ [e[@"id"] UTF8String], [e[@"name"] UTF8String], [e[@"group"] UTF8String],
					[e[@"description"] UTF8String], page.UTF8String, installed });
			}
		}
		return list;
	}

	bool installApp(const std::string& id, std::string& result)
	{
		@autoreleasepool
		{
			NSDictionary* app = nil;
			for (NSDictionary* e in catalog(@"emulators"))
				if ([e[@"id"] isEqual:@(id.c_str())])
					app = e;
			NSString* error = nil;
			NSString* ipa = app ? findIpa(app[@"source"], &error) : nil;
			if (!ipa)
			{
				result = (error ?: @"Not in the list.").UTF8String;
				step("install " + id + ": " + result);
				return false;
			}
			step("install " + id + ": " + ipa.UTF8String);
			NSString* name = app[@"name"];
			bool lc = inLiveContainer();
			dispatch_async(dispatch_get_main_queue(), ^{
				if (!lc)
				{
					for (NSDictionary* i in catalog(@"installers"))
					{
						if (![UIApplication.sharedApplication canOpenURL:[NSURL URLWithString:[i[@"scheme"] stringByAppendingString:@"://"]]])
							continue;
						NSString* link = [i[@"install"] stringByReplacingOccurrencesOfString:@"{url}" withString:escape(ipa)];
						[UIApplication.sharedApplication openURL:[NSURL URLWithString:link] options:@{} completionHandler:nil];
						return;
					}
					UIPasteboard.generalPasteboard.URL = [NSURL URLWithString:ipa];
					message(name, @"LiveContainer, SideStore or AltStore wasn't found. The download link is copied: paste it into your installer.");
					return;
				}
				UIPasteboard.generalPasteboard.string = ipa; // in case the automatic way fails
				// Only the first LiveContainer installs. From another one it can do so while AcroBato stays open
				NSString* first = @"livecontainer";
				bool stay = ![liveContainerScheme() isEqualToString:first];
				if (stay && inUse(first))
				{
					message([@"Install " stringByAppendingString:name], @"Another app is open in the first LiveContainer. "
						"Close it in the app switcher, then try again.");
					return;
				}
				UIAlertController* ask = [UIAlertController alertControllerWithTitle:[@"Install " stringByAppendingString:name]
					message:stay
						? @"The first LiveContainer will open and download it; AcroBato stays open. When it is installed, hold its icon there, open its settings and choose Convert to Shared App."
						: @"LiveContainer will open and download it. If nothing starts: tap +, choose Install from URL, and paste. The link is already copied."
					preferredStyle:UIAlertControllerStyleAlert];
				[ask addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
				[ask addAction:[UIAlertAction actionWithTitle:@"Open LiveContainer" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
					if (stay)
					{
						step("install: sent to the first LiveContainer");
						[UIApplication.sharedApplication openURL:[NSURL URLWithString:[@"livecontainer://install?url="
							stringByAppendingString:escape(ipa)]] options:@{} completionHandler:nil];
						return;
					}
					step(leaveInstallForLiveContainer(ipa) ? "install: left for LiveContainer" : "install: by hand (old LiveContainer)");
					NSString* scheme = liveContainerScheme();
					[UIApplication.sharedApplication openURL:[NSURL URLWithString:[scheme
						stringByAppendingString:@"://livecontainer-launch?bundle-name=ui"]] options:@{} completionHandler:nil];
				}]];
				[topController() presentViewController:ask animated:YES completion:nil];
			});
			result = std::string(name.UTF8String) + ": ready to install";
			return true;
		}
	}
}
