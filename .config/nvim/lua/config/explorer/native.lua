-- The kernel must reject an occupied destination, including a late collision.
-- libuv's rename replaces destinations; never use it as a fallback here.
local M = {}
local ok, ffi = pcall(require, "ffi")
local rename
local path_key = function(path) return path end
if ok and ffi.os == "OSX" then
  ffi.cdef("int renamex_np(const char *, const char *, unsigned int); char *strerror(int);")
  rename = function(src, dst) return ffi.C.renamex_np(src, dst, 4) end -- RENAME_EXCL
elseif ok and ffi.os == "Linux" then
  ffi.cdef("int renameat2(int, const char *, int, const char *, unsigned int); char *strerror(int);")
  local present, symbol = pcall(function() return ffi.C.renameat2 end)
  if present then rename = function(src, dst) return symbol(-100, src, -100, dst, 1) end end
end

-- A conservative macOS collision policy, including case-sensitive volumes:
-- canonical Unicode decomposition plus locale-independent Unicode case fold.
-- It can reject distinct spellings on those volumes, but never guesses an
-- identity when CoreFoundation cannot represent the path. No probe writes.
if vim.uv.os_uname().sysname == "Darwin" then
  local available, cf = pcall(function()
    assert(ok, "LuaJIT FFI is unavailable")
    ffi.cdef([[
      const void *CFStringCreateWithCString(const void *, const char *, unsigned int);
      void *CFStringCreateMutableCopy(const void *, long, const void *);
      void CFStringNormalize(void *, long);
      void CFStringFold(void *, unsigned long, const void *);
      long CFStringGetLength(const void *);
      long CFStringGetMaximumSizeForEncoding(long, unsigned int);
      unsigned char CFStringGetCString(const void *, char *, long, unsigned int);
      const void *CFLocaleCreate(const void *, const void *);
      void CFRelease(const void *);
    ]])
    local library = ffi.load("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    local name = library.CFStringCreateWithCString(nil, "en_US_POSIX", 0x08000100)
    assert(name ~= nil, "Could not create the comparison locale name.")
    local locale = library.CFLocaleCreate(nil, name)
    library.CFRelease(name)
    assert(locale ~= nil, "Could not create the comparison locale.")
    return { library = library, locale = ffi.gc(locale, library.CFRelease) }
  end)
  path_key = function(path)
    if not available then return nil, "Safe Unicode path comparison is unavailable on this Mac." end
    local library = cf.library
    if #path > 65536 then return nil, "Path is too large for safe comparison." end
    local string_ref, mutable
    local success, value = pcall(function()
      -- SDK CFString.h: kCFStringEncodingUTF8, FormD, CaseInsensitive.
      string_ref = library.CFStringCreateWithCString(nil, path, 0x08000100)
      assert(string_ref ~= nil, "Path is not valid UTF-8.")
      mutable = library.CFStringCreateMutableCopy(nil, 0, string_ref)
      assert(mutable ~= nil, "Could not allocate a Unicode path.")
      library.CFStringNormalize(mutable, 0)
      library.CFStringFold(mutable, 1, cf.locale)
      local size = tonumber(library.CFStringGetMaximumSizeForEncoding(library.CFStringGetLength(mutable), 0x08000100)) + 1
      assert(size > 0 and size <= 256 * 1024, "Normalized path is too large.")
      local output = ffi.new("char[?]", size)
      assert(library.CFStringGetCString(mutable, output, size, 0x08000100) ~= 0, "Could not encode the Unicode path.")
      return ffi.string(output)
    end)
    if mutable ~= nil then library.CFRelease(mutable) end
    if string_ref ~= nil then library.CFRelease(string_ref) end
    if not success then return nil, tostring(value) end
    return value
  end
end

M.path_key = path_key

function M.rename(src, dst)
  if not rename then return nil, "Atomic no-overwrite moves are unavailable on this system." end
  if rename(src, dst) == 0 then return true end
  local code = ffi.errno()
  return nil, ffi.string(ffi.C.strerror(code)), code
end

return M
