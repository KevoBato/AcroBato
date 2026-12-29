#pragma once
// Copies AcroBato's bios/ folder into RetroArch's system folder, where its cores look. Plain C++, no iOS needed.
#include <filesystem>
#include <fstream>
#include <regex>
#include <string>
#include <vector>

namespace Bios
{
	namespace fs = std::filesystem;

	// RetroArch's system folder inside its data folder; its settings can name another one
	inline fs::path systemFolder(const fs::path& data)
	{
		static const std::regex setting("^\\s*system_directory\\s*=\\s*\"?~/([^\"]+?)/?\"?\\s*$");
		std::ifstream settings(data / "Documents/RetroArch/config/retroarch.cfg");
		std::smatch found;
		for (std::string line; std::getline(settings, line);)
			if (std::regex_match(line, found, setting) && found[1].str().find("..") == std::string::npos)
				return data / found[1].str();
		return data / "Documents/RetroArch/system";
	}

	// Copies what is missing, subfolders too. Never replaces a file. Returns the copied names; problems go in errors.
	inline std::vector<std::string> copyMissing(const fs::path& from, const fs::path& to, std::vector<std::string>& errors)
	{
		std::vector<std::string> copied;
		std::error_code e;
		fs::recursive_directory_iterator it(from, fs::directory_options::skip_permission_denied, e), end;
		for (; !e && it != end; it.increment(e))
		{
			std::string name = it->path().filename().string();
			std::error_code f;
			if (name[0] == '.' || name == "_info.txt")
			{
				if (it->is_directory(f))
					it.disable_recursion_pending();
				continue;
			}
			if (!it->is_regular_file(f))
				continue;
			fs::path rel = it->path().lexically_relative(from), target = to / rel, part = target;
			part += ".acrobato";
			if (fs::exists(fs::symlink_status(target, f)))
				continue;
			// under another name first: a half copied file must not count as there
			fs::create_directories(target.parent_path(), f);
			if (!f)
				fs::copy_file(it->path(), part, fs::copy_options::overwrite_existing, f);
			if (!f)
				fs::rename(part, target, f);
			if (f)
			{
				errors.push_back(rel.string() + ": " + f.message());
				fs::remove(part, f);
			}
			else
				copied.push_back(rel.string());
		}
		if (e)
			errors.push_back(e.message());
		return copied;
	}
}
