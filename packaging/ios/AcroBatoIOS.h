#pragma once
// AcroBato on iPhone: start-up, screen, background handling and starting games through links.
// Used only when ACROBATO_IOS is defined (scripts/apply-es-ios.py); see docs/ios.md.
#include <string>

struct SDL_Window;

namespace AcroBatoIOS
{
	// Screen in pixels, and the part hidden by the notch (landscape: left/right)
	struct Screen { int width, height, left, right; float scale; };

	void prepare();                       // first thing in main(): folders, log, SDL settings
	void step(const std::string& text);   // one line in the start-up log
	Screen screen(SDL_Window* window, bool waitForLandscape);
	void toPixels(int& x, int& y);        // touch position (points) -> position in the menus (pixels)
	bool inBackground();                  // iOS kills apps that draw while in the background
	void waitForForeground();
	std::string certificates();           // CA list for HTTPS

	// Hands the game to an emulator. False + message if there is no way to try; if the
	// emulator isn't installed, iOS says so later and a message is shown then.
	bool launchGame(const std::string& system, const std::string& emulator, const std::string& core,
	                const std::string& path, std::string& error);
}
