import Toybox.Application;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Background service: fetches the next flight from the server when the face
// asks for it (PilotApp.requestFetch), and at the nightly 03:00 run
// (PilotApp.armNightly) only if the last answer is older than FETCH_FRESH
// and the phone is connected. The request goes through the Garmin Connect
// app on the phone. See SERVER_API.md for the interface.
//
// Sends back to the face (PilotApp.onBackgroundData):
//   {"skip" => true}                                             03:00, still fresh
//   {"err" => -104}                                              03:00, no phone
//   {"std" => epoch or null, "flt" => String, "dest" => String}  on HTTP 200
//   {"err" => code}                                              otherwise
(:background)
class PilotService extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        // A fetch the face asked for (start, "Fetch STD now") is marked
        // pending and always runs. Otherwise this is the 03:00 run: nothing
        // to do if the last answer is still fresh.
        var st = null;
        var ok = null;
        try {
            st = Application.Storage.getValue("fetch");
            ok = Application.Storage.getValue("okAt");
        } catch (e) {
        }
        var asked = (st == FETCH_PENDING);
        if (!asked && ok instanceof Number && Time.now().value() - ok < FETCH_FRESH) {
            pilotLog("bg 03:00: skip (fresh)");
            Background.exit({"skip" => true});
            return;
        }
        if (!asked && !System.getDeviceSettings().phoneConnected) {
            pilotLog("bg 03:00: no phone, no request");
            Background.exit({"err" => -104});   // BLE_CONNECTION_UNAVAILABLE: no request
            return;
        }
        pilotLog(asked ? "bg: fetching (asked)" : "bg 03:00: fetching");
        var headers = {
            "Accept" => "application/json",
            "Authorization" => "Bearer " + ServerConfig.TOKEN
        };
        Communications.makeWebRequest(ServerConfig.URL, null, {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :headers => headers,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, method(:onReceive));
    }

    function onReceive(code as Number, data as Dictionary or String or Null) as Void {
        pilotLog("bg: http " + code);
        if (code != 200 || !(data instanceof Dictionary)) {
            Background.exit({"err" => code});
            return;
        }
        var std = data["std"];
        if (std instanceof Long || std instanceof Float || std instanceof Double) {
            std = std.toNumber();
        }
        if (std != null && !(std instanceof Number)) {
            Background.exit({"err" => -2001});   // malformed answer
            return;
        }
        Background.exit({
            "std" => std,
            "flt" => clean(data["flt"]),
            "dest" => clean(data["dest"])
        });
    }

    // Short display string: at most 8 characters, upper case
    private function clean(v) as String {
        if (!(v instanceof String)) {
            return "";
        }
        var s = v.toUpper();
        return (s.length() > 8) ? s.substring(0, 8) as String : s;
    }
}
