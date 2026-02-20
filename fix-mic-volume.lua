-- fix-mic-volume.lua
--
-- Forces built-in mic (alsa_card.pci-0000_06_00.6) input route to 20% volume
-- after any Route param change. Catches GNOME override (sets 1.0 on default
-- source switch) and any other volume drift.
--
-- Volume math: PipeWire stores cubic volume. 20% displayed = 0.2^3 = 0.008
-- Only affects analog-input-internal-mic route on the specific ALSA card.
-- USB mics and all other devices are NOT affected.
--
-- Hook runs after device/store-or-restore-routes so that:
--   1. GNOME sets 1.0 → params-changed → store saves 1.0 → THIS hook fixes to 0.008
--   2. Next params-changed → store saves 0.008 → THIS hook sees target, no-op
--   No infinite loop due to tolerance check.

cutils = require ("common-utils")
log = Log.open_topic ("s-fix-mic")

local DEVICE_NAME  = "alsa_card.pci-0000_06_00.6"
local ROUTE_NAME   = "analog-input-internal-mic"
local TARGET_CUBIC = 0.008    -- 0.2^3 → displays as 20%
local TOLERANCE    = 0.001

SimpleEventHook {
  name = "device/fix-builtin-mic-volume",
  after = { "device/store-or-restore-routes" },
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-params-changed" },
      Constraint { "event.subject.param-id", "=", "Route" },
    },
  },
  execute = function (event)
    local device = event:get_subject ()
    local dev_name = device.properties["device.name"]

    if dev_name ~= DEVICE_NAME then
      return
    end

    for p in device:iterate_params ("Route") do
      local route = cutils.parseParam (p, "Route")
      if not route then goto next_route end
      if route.name ~= ROUTE_NAME then goto next_route end
      if not route.props then goto next_route end

      local props = route.props.properties or {}
      local cvols = props.channelVolumes
      if not cvols then goto next_route end

      -- Check if any channel deviates from target
      local needs_fix = false
      for _, v in ipairs (cvols) do
        if math.abs (v - TARGET_CUBIC) > TOLERANCE then
          needs_fix = true
          break
        end
      end

      if not needs_fix then
        goto next_route
      end

      log:info (device, string.format (
        "fixing mic volume: %.6f -> %.6f", cvols[1], TARGET_CUBIC))

      -- Build new channelVolumes array (same channel count)
      local new_vols = {}
      for i = 1, #cvols do
        new_vols[i] = TARGET_CUBIC
      end
      table.insert (new_vols, 1, "Spa:Float")

      -- Build props Pod (same pattern as apply-routes.lua)
      local new_props = {
        "Spa:Pod:Object:Param:Props", "Route",
        mute = props.mute or false,
        channelVolumes = Pod.Array (new_vols),
      }

      -- Preserve channelMap
      if props.channelMap then
        local cmap = {}
        for i, v in ipairs (props.channelMap) do
          cmap[i] = v
        end
        table.insert (cmap, 1, "Spa:Enum:AudioChannel")
        new_props.channelMap = Pod.Array (cmap)
      end

      -- Preserve latencyOffsetNsec
      if props.latencyOffsetNsec then
        new_props.latencyOffsetNsec = props.latencyOffsetNsec
      end

      -- Set the corrected Route param on device
      local param = Pod.Object {
        "Spa:Pod:Object:Param:Route", "Route",
        index = route.index,
        device = route.device,
        props = Pod.Object (new_props),
        save = true,
      }

      device:set_param ("Route", param)

      log:info (device, "mic volume fixed to 20%")

      ::next_route::
    end
  end
}:register ()