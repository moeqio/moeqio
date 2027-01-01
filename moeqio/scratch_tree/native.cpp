#include <cerrno>
#include <cstdlib>
#include <filesystem>
#include <memory>
#include <new>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

namespace fs = std::filesystem;
namespace {
struct Tree {
    std::string path;
    struct stat identity{};
};
}

// Resolve the parent before creation: the body may change cwd. Only an
// internally issued Tree (never a caller-supplied path) can be cleaned up.
extern "C" int moeqio_scratch_open(const char* parent, Tree** out) noexcept {
    try {
        std::error_code ec;
        auto dir = fs::canonical(parent, ec);
        if (ec) return ec.value();
        auto tree = std::make_unique<Tree>();
        tree->path = (dir / "scratch-XXXXXX").native();
        if (!mkdtemp(tree->path.data())) return errno;
        if (lstat(tree->path.c_str(), &tree->identity) != 0) {
            int err = errno;
            rmdir(tree->path.c_str());
            return err;
        }
        *out = tree.release();
        return 0;
    } catch (const std::bad_alloc&) { return ENOMEM; }
      catch (...) { return EIO; }
}

extern "C" const char* moeqio_scratch_path(const Tree* tree) noexcept {
    return tree->path.c_str();
}

extern "C" int moeqio_scratch_close(Tree* owned) noexcept {
    std::unique_ptr<Tree> tree(owned);
    struct stat current;
    if (lstat(tree->path.c_str(), &current) != 0) return errno;
    if (current.st_dev != tree->identity.st_dev ||
        current.st_ino != tree->identity.st_ino) return ESTALE;
    try {
        std::error_code ec;
        fs::remove_all(tree->path, ec);  // Removes symlinks, not their targets.
        return ec.value();
    } catch (const std::bad_alloc&) { return ENOMEM; }
      catch (...) { return EIO; }
}
