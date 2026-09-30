-- PulseAudio owns the ALSA devices on the Noble KDE image. Keep PipeWire for
-- Wayland portal/video use, but do not let WirePlumber claim the same cards.
alsa_monitor.enabled = false
