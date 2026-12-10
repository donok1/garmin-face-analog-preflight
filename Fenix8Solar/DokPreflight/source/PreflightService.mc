import Toybox.Application;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

// Background service: fetches the next flight from the server once, when
// the face asks for it (PreflightApp.requestFetch). The request goes through
// the Garmin Connect app on the phone. See SERVER_API.md for the interface.
//
// Sends back to the face (PreflightApp.onBackgroundData):
//   {"std" => epoch or null, "flt" => String, "dest" => String}  on HTTP 200
//   {"err" => code}                                              otherwise
(:background)
class PreflightService extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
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
