#pragma once
// Artwork lookups for ExternalScraper.cpp on iPhone, where apps can't run other programs: the libretro and
// GameTDB (DS) parts of packaging/scraper/acrobato_scrape.py, with the same matching
// (but a sequel never gets another part's cover, and demos and betas come last). Not LaunchBox (110 MB database).
// ScrapeSystems.h (system -> libretro folder names) is written from that script by scripts/apply-es-ios.py.
#include <algorithm>
#include <cstdio>
#include <ctime>
#include <fstream>
#include <functional>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <sys/stat.h>
#include <tuple>
#include <vector>
#include <rapidjson/stringbuffer.h>
#include <rapidjson/writer.h>
#include "ScrapeSystems.h"

namespace Scrape
{
	typedef std::vector<std::string> Names;
	// HTTP status, 0 = no connection. body == nullptr: only ask whether it exists
	typedef std::function<int(const std::string& url, std::string* body)> Fetch;

	struct Result { std::string name; std::map<std::string, std::string> media; };

	inline bool alnum(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'); }
	inline bool digits(const std::string& s) { return !s.empty() && s.find_first_not_of("0123456789") == std::string::npos; }

	inline std::string lower(std::string s)
	{
		for (char& c : s)
			if (c >= 'A' && c <= 'Z')
				c += 32;
		return s;
	}

	inline std::string trim(const std::string& s)
	{
		size_t a = s.find_first_not_of(" \t\r\n");
		return a == std::string::npos ? "" : s.substr(a, s.find_last_not_of(" \t\r\n") - a + 1);
	}

	// "Name (USA) [!]" -> "Name"
	inline std::string stripTags(const std::string& s)
	{
		std::string out;
		for (size_t i = 0; i < s.size(); i++)
		{
			size_t end = s[i] == '(' || s[i] == '[' ? s.find_first_of(")]", i + 1) : std::string::npos;
			if (end == std::string::npos)
			{
				out += s[i];
				continue;
			}
			out.erase(out.find_last_not_of(" \t") + 1);
			i = end;
		}
		return trim(out);
	}

	inline Names tokens(const std::string& s) // of an already lower-case title
	{
		Names out;
		std::string word;
		for (char c : s + " ")
			if (alnum(c))
				word += c;
			else
			{
				if (!word.empty())
					out.push_back(word);
				word.clear();
				if (c == '&')
					out.push_back("and");
			}
		return out;
	}

	inline std::string arabic(const std::string& w, int most)
	{
		static const char* roman[] = { "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x" };
		for (int i = 0; i + 2 <= most; i++)
			if (w == roman[i])
				return std::to_string(i + 2);
		return w;
	}

	// Same for "The Legend of X II" and "Legend of X 2, The"
	inline std::string norm(const std::string& name)
	{
		std::string s = lower(stripTags(name)), out;
		if (s.size() > 5 && s.compare(s.size() - 5, 5, ", the") == 0)
			s.resize(s.size() - 5);
		else if (s.compare(0, 4, "the ") == 0)
			s.erase(0, 4);
		for (auto& w : tokens(s))
			out += arabic(w, 6);
		return out;
	}

	inline std::set<std::string> words(const std::string& name)
	{
		static const std::set<std::string> stop = { "the", "of", "a", "an", "and", "in", "on", "to", "de", "la", "le", "les", "no", "vs" };
		std::set<std::string> out;
		for (auto& w : tokens(lower(stripTags(name))))
			if (!stop.count(w))
				out.insert(arabic(w, 10));
		return out;
	}

	// Letters in common, in order (Python's difflib)
	inline size_t matching(const std::string& a, size_t a0, size_t a1, const std::string& b, size_t b0, size_t b1)
	{
		size_t best = 0, x = a0, y = b0;
		std::vector<size_t> row(b1 - b0 + 1), last(b1 - b0 + 1);
		for (size_t i = a0; i < a1; i++, last.swap(row))
			for (size_t j = b0; j < b1; j++)
			{
				row[j - b0 + 1] = a[i] == b[j] ? last[j - b0] + 1 : 0;
				if (row[j - b0 + 1] > best)
				{
					best = row[j - b0 + 1];
					x = i + 1 - best;
					y = j + 1 - best;
				}
			}
		return best ? best + matching(a, a0, x, b, b0, y) + matching(a, x + best, a1, b, y + best, b1) : 0;
	}

	inline double similar(const std::string& a, const std::string& b)
	{
		double total = a.size() + b.size();
		if (total == 0 || 2 * std::min(a.size(), b.size()) / total < 0.85)
			return 0;
		return 2 * matching(a, 0, a.size(), b, 0, b.size()) / total;
	}

	// Titles sharing the wanted one's words. Numbers must agree, so sequels don't mix
	inline Names fuzzy(const std::string& wanted, const Names& titles, size_t limit)
	{
		auto numbers = [](const std::set<std::string>& w) { std::set<std::string> n; for (auto& x : w) if (digits(x)) n.insert(x); return n; };
		typedef std::pair<double, std::string> Scored;
		std::vector<Scored> found;
		auto w = words(wanted);
		if (w.empty())
			return {};
		for (auto& t : titles)
		{
			auto c = words(t);
			if (c.empty() || numbers(c) != numbers(w))
				continue;
			size_t hit = 0;
			for (auto& x : w)
				hit += c.count(x);
			if (hit >= 0.75 * w.size())
				found.push_back({ (double)hit / w.size() * 0.7 + (double)hit / c.size() * 0.3, t });
		}
		if (found.empty()) // spelling differences
		{
			std::map<std::string, std::string> byNorm;
			for (auto& t : titles)
				if (numbers(words(t)) == numbers(w)) // no "Part 2" cover for "Part 9"
					byNorm[norm(t)] = t;
			std::string n = norm(wanted);
			for (auto& t : byNorm)
			{
				double s = similar(t.first, n);
				if (s >= 0.85)
					found.push_back({ s, t.second });
			}
		}
		std::sort(found.begin(), found.end(), [](const Scored& a, const Scored& b) {
			if (a.first != b.first)
				return a.first > b.first;
			return a.second.size() != b.second.size() ? a.second.size() < b.second.size() : a.second > b.second;
		});
		Names out;
		for (auto& f : found)
			if (out.size() < limit)
				out.push_back(f.second);
		return out;
	}

	inline std::string quote(const std::string& s)
	{
		std::string out;
		char hex[4];
		for (unsigned char c : s)
			if (alnum(c) || c == '_' || c == '.' || c == '-' || c == '~' || c == '/')
				out += c;
			else
			{
				snprintf(hex, sizeof(hex), "%%%02X", c);
				out += hex;
			}
		return out;
	}

	inline std::string unquote(const std::string& s)
	{
		std::string out;
		for (size_t i = 0; i < s.size(); i++)
			if (s[i] == '%' && i + 2 < s.size() && isxdigit((unsigned char)s[i + 1]) && isxdigit((unsigned char)s[i + 2]))
			{
				out += (char)std::stoi(s.substr(i + 1, 2), nullptr, 16);
				i += 2;
			}
			else
				out += s[i];
		return out;
	}

	// The game's file name without its ending, then its name in the menus
	inline Names romNames(const std::string& file, const std::string& name)
	{
		std::string stem = file.substr(file.find_last_of('/') + 1);
		for (int i = 0; i < 2; i++) // "x.nes.zip"
		{
			size_t dot = stem.find_last_of('.');
			if (dot == std::string::npos || dot == 0)
				break;
			std::string ext = lower(stem.substr(dot + 1));
			bool isExt = !ext.empty() && ext.size() <= 4 && std::all_of(ext.begin(), ext.end(), alnum); // not "Dr. Mario"
			if (!isExt)
				break;
			stem.resize(dot);
			if (ext != "zip" && ext != "7z")
				break;
		}
		Names out = { stem };
		if (!name.empty() && name != stem)
			out.push_back(name);
		return out;
	}

	// Pictures' names for one system. Exact name first, then same title (the game's own region first), then close titles
	inline Names bestNames(const Names& wanted, const Names& available, size_t limit)
	{
		std::set<std::string> all(available.begin(), available.end());
		std::map<std::string, Names> byNorm;
		for (auto& a : available)
			byNorm[norm(a)].push_back(a);

		std::string region;
		for (auto& t : tokens(lower(wanted[0].substr(std::min(wanted[0].find('('), wanted[0].size())))))
			for (const char* r : { "usa", "europe", "japan", "world" })
				if (region.empty() && t == r)
					region = r;

		Names out;
		auto add = [&out](const std::string& a) { if (std::find(out.begin(), out.end(), a) == out.end()) out.push_back(a); };
		auto sorted = [&](const std::string& title) {
			Names same = byNorm.count(title) ? byNorm[title] : Names();
			auto rank = [&](const std::string& a) {
				Names tags = tokens(lower(a.substr(std::min(a.find('('), a.size()))));
				auto has = [&tags](const std::string& t) { return std::find(tags.begin(), tags.end(), t) != tags.end(); };
				bool unfinished = has("demo") || has("beta") || has("proto") || has("sample") || has("promo") || has("kiosk") || has("pirate");
				bool other = region.empty() ? !has("usa") && !has("world") : !has(region);
				return std::make_tuple(unfinished, other, a.size()); };
			std::stable_sort(same.begin(), same.end(), [&](const std::string& a, const std::string& b) { return rank(a) < rank(b); });
			return same;
		};

		for (std::string w : wanted)
		{
			for (char& c : w)
				if (std::string("&*/:`<>?\\|\"").find(c) != std::string::npos)
					c = '_'; // as libretro names its files
			if (all.count(w))
				add(w);
		}
		for (auto& w : wanted)
			for (auto& a : sorted(norm(w)))
				add(a);
		if (out.size() < limit)
		{
			std::set<std::string> titles;
			for (auto& a : available)
				titles.insert(stripTags(a));
			for (auto& t : fuzzy(wanted.back(), Names(titles.begin(), titles.end()), limit))
			{
				Names same = sorted(norm(t));
				if (!same.empty())
					add(same[0]);
			}
		}
		if (out.size() > limit)
			out.resize(limit);
		return out;
	}

	// File names (without .png) in one folder of thumbnails.libretro.com. Kept for a week; false = no connection
	inline bool listing(const std::string& url, const std::string& cacheFile, const Fetch& fetch, Names& names)
	{
		struct stat st;
		std::string line;
		if (stat(cacheFile.c_str(), &st) == 0 && time(nullptr) - st.st_mtime < 7 * 86400)
		{
			std::ifstream in(cacheFile);
			while (std::getline(in, line))
				names.push_back(line);
			if (!names.empty())
				return true;
		}
		std::string html;
		int status = fetch(url, &html);
		if (status == 404)
			return true; // this system has no such pictures
		if (status != 200)
			return false;
		std::set<std::string> found;
		for (size_t i = html.find("href=\""); i != std::string::npos; i = html.find("href=\"", i))
		{
			i += 6;
			size_t end = html.find('"', i);
			if (end == std::string::npos)
				break;
			std::string h = html.substr(i, end - i);
			if (h.size() > 4 && h.compare(h.size() - 4, 4, ".png") == 0 && h.find_first_of("/?") == std::string::npos)
				found.insert(unquote(h.substr(0, h.size() - 4)));
		}
		names.assign(found.begin(), found.end());
		std::ofstream out(cacheFile + ".part");
		for (auto& n : names)
			out << n << "\n";
		out.close();
		if (out)
			rename((cacheFile + ".part").c_str(), cacheFile.c_str());
		return true;
	}

	inline std::vector<Result> libretro(const std::string& system, const Names& wanted, bool manual,
	                                    const std::string& cache, const Fetch& fetch, std::string& error)
	{
		static const std::string site = "https://thumbnails.libretro.com/";
		// the last system's lists stay in memory: scraping goes system by system
		static std::map<std::string, Names> lists;
		std::vector<Result> results;
		auto folders = SYSTEMS.find(system);
		if (folders == SYSTEMS.end())
			return results;
		auto list = [&](const std::string& folder, const std::string& kind) -> const Names* {
			std::string key = folder + "." + kind;
			auto it = lists.find(key);
			if (it != lists.end())
				return &it->second;
			if (lists.size() >= 6)
				lists.clear();
			Names names;
			if (!listing(site + quote(folder) + "/" + kind + "/", cache + "/" + key + ".txt", fetch, names))
				return nullptr;
			return &(lists[key] = names);
		};
		// While the site updates, its cache can say "missing" for a listed picture. A new address goes past that
		auto picture = [&](const std::string& folder, const std::string& kind, const std::string& name) {
			std::string url = site + quote(folder) + "/" + kind + "/" + quote(name) + ".png";
			return fetch(url, nullptr) == 404 ? url + "?day=" + std::to_string(time(nullptr) / 86400) : url;
		};
		for (auto& folder : folders->second)
		{
			auto boxes = list(folder, "Named_Boxarts");
			if (!boxes)
			{
				error = "Could not reach thumbnails.libretro.com. Check the internet connection.";
				continue;
			}
			for (auto& match : bestNames(wanted, *boxes, manual ? 5 : 1))
			{
				Result r = { stripTags(match), { { "box2d", picture(folder, "Named_Boxarts", match) } } };
				for (auto kind : { std::make_pair("screenshot", "Named_Snaps"), std::make_pair("titleshot", "Named_Titles") })
				{
					auto names = list(folder, kind.second);
					if (names && std::binary_search(names->begin(), names->end(), match))
						r.media[kind.first] = picture(folder, kind.second, match);
				}
				results.push_back(r);
			}
			if (!results.empty())
				break;
		}
		return results;
	}

	inline std::vector<Result> gametdb(const std::string& system, const std::string& file, const Names& wanted, const Fetch& fetch)
	{
		char head[16] = {};
		std::ifstream in(file, std::ios::binary);
		if (system != "nds" || !in.read(head, sizeof(head)))
			return {};
		std::string code(head + 12, 4); // the game's code, e.g. "AMCE"
		for (char c : code)
			if (!alnum(c) || (c >= 'a' && c <= 'z'))
				return {};
		static const std::map<char, std::string> regions = { { 'E', "US" }, { 'J', "JA" }, { 'K', "KO" }, { 'D', "DE" },
			{ 'F', "FR" }, { 'S', "ES" }, { 'I', "IT" }, { 'U', "AU" } };
		Names tries = { regions.count(code[3]) ? regions.at(code[3]) : "EN" };
		for (const char* r : { "US", "EN" })
			if (tries[0] != r)
				tries.push_back(r);
		for (auto& r : tries)
		{
			std::string cover = "https://art.gametdb.com/ds/coverHQ/" + r + "/" + code + ".jpg";
			if (fetch(cover, nullptr) == 200)
				return { { stripTags(wanted[0]), { { "box2d", cover },
					{ "cartridge", "https://art.gametdb.com/ds/cart/" + r + "/" + code + ".png" } } } };
		}
		return {};
	}

	// Same JSON as acrobato-scrape prints
	inline std::string run(const std::string& source, const std::string& system, const std::string& file,
	                       const std::string& name, bool manual, const std::string& cache, const Fetch& fetch)
	{
		static std::mutex one; // scraping many games asks from several threads
		std::string error;
		Names wanted = romNames(file, name);
		std::vector<Result> results;
		if (source == "libretro")
		{
			std::lock_guard<std::mutex> lock(one);
			results = libretro(system, wanted, manual, cache, fetch, error);
		}
		else if (source == "gametdb")
			results = gametdb(system, file, wanted, fetch);

		rapidjson::StringBuffer buffer;
		rapidjson::Writer<rapidjson::StringBuffer> json(buffer);
		if (results.empty() && !error.empty())
		{
			json.StartObject();
			json.Key("error");
			json.String(error.c_str());
			json.EndObject();
			return buffer.GetString();
		}
		json.StartArray();
		for (auto& r : results)
		{
			json.StartObject();
			json.Key("name");
			json.String(r.name.c_str());
			json.Key("media");
			json.StartObject();
			for (auto& m : r.media)
			{
				json.Key(m.first.c_str());
				json.String(m.second.c_str());
			}
			json.EndObject();
			json.EndObject();
		}
		json.EndArray();
		return buffer.GetString();
	}
}
