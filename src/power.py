"""Poll queued IOKit notifications on the controller thread, without a worker."""
import ctypes as c
import subprocess


class PowerMonitor:
    def __init__(self):
        self.dirty = True
        self.source = None
        ptr = c.c_void_p
        try:
            io = self.io = c.CDLL("/System/Library/Frameworks/IOKit.framework/IOKit")
            cf = self.cf = c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
            def bind(lib, name, result, *args):
                fn = getattr(lib, name)
                fn.argtypes, fn.restype = args, result

            callback = c.CFUNCTYPE(None, ptr)
            self.callback = callback(self.changed)
            bind(io, "IOPSNotificationCreateRunLoopSource", ptr, callback, ptr)
            bind(io, "IOPSCopyPowerSourcesInfo", ptr)
            bind(io, "IOPSGetProvidingPowerSourceType", ptr, ptr)
            bind(cf, "CFStringGetCString", c.c_bool, ptr, ptr, c.c_long, c.c_uint32)
            bind(cf, "CFRelease", None, ptr)
            bind(cf, "CFRunLoopGetCurrent", ptr)
            bind(cf, "CFRunLoopAddSource", None, ptr, ptr, ptr)
            bind(cf, "CFRunLoopSourceInvalidate", None, ptr)
            bind(cf, "CFRunLoopRunInMode", c.c_int32, ptr, c.c_double, c.c_bool)
            self.mode = ptr.in_dll(cf, "kCFRunLoopDefaultMode")
            self.source = io.IOPSNotificationCreateRunLoopSource(self.callback, None)
            if self.source:
                cf.CFRunLoopAddSource(cf.CFRunLoopGetCurrent(), self.source, self.mode)
        except (OSError, AttributeError, ValueError):
            self.io = None

    def changed(self, _):
        self.dirty = True

    def pending(self):
        if self.source:
            self.cf.CFRunLoopRunInMode(self.mode, 0, True)
        return self.dirty

    def read(self):
        self.dirty = False
        info = self.io and self.io.IOPSCopyPowerSourcesInfo()
        if info:
            try:
                name = self.io.IOPSGetProvidingPowerSourceType(info)
                buf = c.create_string_buffer(64)
                if name and self.cf.CFStringGetCString(name, buf, len(buf), 0x08000100):
                    return "battery" if buf.value == b"Battery Power" else "ac"
            finally:
                self.cf.CFRelease(info)
        try:
            out = subprocess.check_output(["/usr/bin/pmset", "-g", "batt"], timeout=2)
            return "battery" if b"Battery Power" in out else "ac"
        except (OSError, subprocess.SubprocessError):
            return "ac"

    def close(self):
        if self.source:
            self.cf.CFRunLoopSourceInvalidate(self.source)
            self.cf.CFRelease(self.source)
            self.source = None
