// AcroBato Test: a tiny app that checks, on the real phone, the things AcroBato relies on.
// Slowly changing background = drawing works. A white square follows the finger = touch works.
#import <UIKit/UIKit.h>
#include <OpenGLES/ES3/gl.h>
#include <SDL.h>
#include <SDL_main.h>
#include <SDL_syswm.h>
#include <cmath>
#include <string>
#include "../AcroBatoIOS.h"

static UILabel* label;
static NSMutableString* report;

static void line(NSString* text)
{
	AcroBatoIOS::step(text.UTF8String);
	[report appendFormat:@"%@\n", text];
	label.text = report;
}

static void apps(NSString* title, NSString* folder)
{
	NSError* error = nil;
	NSArray* names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:&error];
	line([NSString stringWithFormat:@"%@: %@", title, names ? [names componentsJoinedByString:@", "] : error.localizedDescription]);
}

static UIButton* button(UIStackView* row, NSString* title, void (^action)())
{
	UIButton* b = [UIButton buttonWithConfiguration:UIButtonConfiguration.filledButtonConfiguration
		primaryAction:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction*) { action(); }]];
	[row addArrangedSubview:b];
	return b;
}

static void go(NSString* link)
{
	line([@"opening " stringByAppendingString:link]);
	[UIApplication.sharedApplication openURL:[NSURL URLWithString:link] options:@{} completionHandler:^(BOOL ok) {
		line(ok ? @"-> iOS accepted it" : @"-> iOS refused it (app missing?)");
	}];
}

static void play(const char* emulator, const char* core, NSString* game)
{
	std::string error;
	if (!AcroBatoIOS::launchGame("test", emulator, core, game.fileSystemRepresentation, error))
		line(@(error.c_str()));
}

int main(int, char**)
{
	report = [NSMutableString string];
	AcroBatoIOS::prepare();
	SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER | SDL_INIT_AUDIO);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
	SDL_Window* window = SDL_CreateWindow("AcroBato Test", 0, 0, 0, 0,
		SDL_WINDOW_FULLSCREEN | SDL_WINDOW_OPENGL | SDL_WINDOW_ALLOW_HIGHDPI);
	SDL_GLContext context = window ? SDL_GL_CreateContext(window) : nullptr;
	AcroBatoIOS::Screen screen = AcroBatoIOS::screen(window, true);
	GLint fbo = 0;
	glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fbo);

	SDL_SysWMinfo wm;
	SDL_VERSION(&wm.version);
	SDL_GetWindowWMInfo(window, &wm);
	UIView* view = wm.info.uikit.window.rootViewController.view;
	float left = screen.left / screen.scale + 12;
	label = [[UILabel alloc] initWithFrame:CGRectMake(left, 8, view.bounds.size.width - 2 * left, view.bounds.size.height - 70)];
	label.numberOfLines = 0;
	label.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
	label.textColor = UIColor.whiteColor;
	[view addSubview:label];

	NSString* docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
	const char* lc = getenv("LC_HOME_PATH");
	line([NSString stringWithFormat:@"AcroBato Test, iOS %@, %s", UIDevice.currentDevice.systemVersion, lc ? "inside LiveContainer" : "not in LiveContainer"]);
	line([NSString stringWithFormat:@"drawing: %s %s, framebuffer %d", context ? "OK," : "FAILED,", context ? (const char*)glGetString(GL_VERSION) : SDL_GetError(), fbo]);
	line([NSString stringWithFormat:@"screen: %d x %d pixels, notch %d", screen.width, screen.height, screen.left]);
	line([NSString stringWithFormat:@"sound: %s   controllers: %d", SDL_GetCurrentAudioDriver() ?: SDL_GetError(), SDL_NumJoysticks()]);
	BOOL wrote = [@"ok" writeToFile:[docs stringByAppendingPathComponent:@"test.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
	line([NSString stringWithFormat:@"writing files: %s", wrote ? "OK" : "FAILED"]);
	if (lc)
		apps(@"apps in LiveContainer", [@(lc) stringByAppendingPathComponent:@"Documents/Applications"]);
	NSString* nes = [docs stringByAppendingPathComponent:@"roms/nes"];
	NSString* psp = [docs stringByAppendingPathComponent:@"roms/psp"];
	for (NSString* d in @[nes, psp])
		[NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
	apps(@"games in roms/nes", nes);

	NSString* (^first)(NSString*) = ^(NSString* dir) {
		NSString* name = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil].firstObject;
		return name ? [dir stringByAppendingPathComponent:name] : (NSString*)nil;
	};
	UIStackView* row = [[UIStackView alloc] initWithFrame:CGRectMake(left, view.bounds.size.height - 56, view.bounds.size.width - 2 * left, 36)];
	row.spacing = 8;
	row.distribution = UIStackViewDistributionFillEqually;
	[view addSubview:row];
	button(row, @"NES game", ^{ NSString* g = first(nes); g ? play("libretro", "fceumm", g) : line(@"Put a .nes file in roms/nes first"); });
	button(row, @"PSP game", ^{ NSString* g = first(psp); g ? play("ppsspp", "ppsspp", g) : line(@"Put a .iso file in roms/psp first"); });
	button(row, @"RetroArch", ^{ go(@"retroarch://start"); });
	button(row, @"Get PPSSPP", ^{
		line(@"asking GitHub for the newest PPSSPP...");
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			std::string text;
			AcroBatoIOS::installApp("ppsspp", text);
			NSString* shown = @(text.c_str());
			dispatch_async(dispatch_get_main_queue(), ^{ line(shown); });
		});
	});
	AcroBatoIOS::step("READY: test app running");

	int x = -1, y = -1;
	for (;;)
	{
		SDL_Event event;
		while (SDL_PollEvent(&event))
		{
			if (event.type == SDL_MOUSEMOTION) { x = event.motion.x; y = event.motion.y; }
			if (event.type == SDL_MOUSEBUTTONDOWN) { x = event.button.x; y = event.button.y; }
			if (event.type == SDL_CONTROLLERBUTTONDOWN) line(@"controller button works");
			if (event.type == SDL_CONTROLLERDEVICEADDED) SDL_GameControllerOpen(event.cdevice.which);
		}
		AcroBatoIOS::waitForForeground();
		float t = SDL_GetTicks() / 2000.0f;
		glDisable(GL_SCISSOR_TEST);
		glClearColor(0.15f, 0.15f + 0.15f * sinf(t), 0.45f, 1);
		glClear(GL_COLOR_BUFFER_BIT);
		if (x >= 0)
		{
			int px = x * screen.scale, py = y * screen.scale, s = 40;
			glEnable(GL_SCISSOR_TEST);
			glScissor(px - s, screen.height - py - s, 2 * s, 2 * s);
			glClearColor(1, 1, 1, 1);
			glClear(GL_COLOR_BUFFER_BIT);
		}
		SDL_GL_SwapWindow(window);
	}
}
