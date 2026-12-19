#pragma once

#include <cstdint>
#include <ctime>
#include <filesystem>
#include <string>
#include <string_view>

namespace seamless {

// Save backups (spec F5.3): the plugin only ever COPIES the game's save folder; it never writes to it.

struct BackupSettings {
    bool enabled = true;
    int keep = 10;
};

struct BackupResult {
    bool ok = false;
    std::string message;
    std::filesystem::path destination;
    std::size_t files = 0;
    std::uintmax_t bytes = 0;
    std::size_t verified = 0; // copies read back and compared byte for byte with their save file
    int removed = 0;
};

// Reads save_backup_on_launch / save_backups_to_keep from the mod's config.json text. Missing or invalid -> defaults.
BackupSettings parse_backup_settings(std::string_view config_json);

// UTC "YYYYMMDD-HHMMSS".
std::string utc_stamp(std::time_t t);

// True for folder names produced by utc_stamp (only those are ever deleted by rotation).
bool is_stamp(std::string_view name);

// True when both files can be read and hold the same bytes.
bool same_content(const std::filesystem::path& a, const std::filesystem::path& b);

// Copies `source` into `backups_root / stamp`, reads every copy back and compares it with its save file (any
// difference fails the backup and removes it), then deletes the oldest stamp-named folders beyond `keep`.
BackupResult backup_saves(const std::filesystem::path& source, const std::filesystem::path& backups_root,
                          const std::string& stamp, int keep);

} // namespace seamless
