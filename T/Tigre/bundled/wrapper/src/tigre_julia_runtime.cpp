#include "tigre_julia_runtime.hpp"

#include <cstring>
#include <vector>

namespace {
class ErrorText {
public:
    void assign(const char* value) noexcept {
        clear();
        if (value == nullptr || *value == '\0') {
            return;
        }
        try {
            text_.assign(value, value + std::strlen(value) + 1);
        } catch (...) {
            unavailable_ = true;
        }
    }

    void clear() noexcept {
        text_.clear();
        unavailable_ = false;
    }

    const char* get() const noexcept {
        if (unavailable_) {
            return "could not store native error text";
        }
        return text_.empty() ? "" : text_.data();
    }

private:
    std::vector<char> text_;
    bool unavailable_ = false;
};

thread_local ErrorText g_last_error_message;
thread_local ErrorText g_last_error_tag;
}  // namespace

TigreJuliaError::TigreJuliaError(const char* tag, const char* message)
    : std::runtime_error(message == nullptr ? "unknown TIGRE error" : message) {
    // Own the tag without introducing a std::string ABI dependency.
    if (tag != nullptr && *tag != '\0') {
        m_tag.assign(tag, tag + std::strlen(tag) + 1);
    }
}

const char* TigreJuliaError::tag() const noexcept {
    return m_tag.empty() ? "" : m_tag.data();
}

void tigre_julia_set_last_error(const char* tag, const char* message) noexcept {
    g_last_error_tag.assign(tag);
    g_last_error_message.assign(message);
}

extern "C" void tigre_julia_clear_last_error(void) noexcept {
    g_last_error_tag.clear();
    g_last_error_message.clear();
}

extern "C" const char* tigre_julia_last_error_message(void) noexcept {
    return g_last_error_message.get();
}

extern "C" const char* tigre_julia_last_error_tag(void) noexcept {
    return g_last_error_tag.get();
}

[[noreturn]] void tigre_julia_throw(const char* tag, const char* message) {
    tigre_julia_set_last_error(tag, message);
    throw TigreJuliaError(tag, message);
}
