import Toybox.Complications;
import Toybox.Lang;

// Data that can be shown in a ring. The numbers are the stored setting
// values (Ring1..Ring3 properties) and must stay stable.
module DokData {

    const BODY_BATTERY = 0;
    const STEPS = 1;
    const SUN = 2;
    const HEART_RATE = 3;
    const STRESS = 4;
    const FLOORS = 5;
    const INTENSITY = 6;
    const CALORIES = 7;
    const BATTERY = 8;
    const SOLAR = 9;
    const RECOVERY = 10;
    const ALTITUDE = 11;
    const TEMPERATURE = 12;
    const COUNT = 13;

    // Display names, indexed by the ids above
    function names() as Array<ResourceId> {
        return [
            Rez.Strings.DataBodyBattery,
            Rez.Strings.DataSteps,
            Rez.Strings.DataSun,
            Rez.Strings.DataHeartRate,
            Rez.Strings.DataStress,
            Rez.Strings.DataFloors,
            Rez.Strings.DataIntensity,
            Rez.Strings.DataCalories,
            Rez.Strings.DataBattery,
            Rez.Strings.DataSolar,
            Rez.Strings.DataRecovery,
            Rez.Strings.DataAltitude,
            Rez.Strings.DataTemperature
        ] as Array<ResourceId>;
    }

    function accentNames() as Array<ResourceId> {
        return [
            Rez.Strings.Orange,
            Rez.Strings.Red,
            Rez.Strings.Yellow,
            Rez.Strings.Green,
            Rez.Strings.Cyan,
            Rez.Strings.Blue,
            Rez.Strings.Magenta
        ] as Array<ResourceId>;
    }

    // Native glance / widget opened by touch-and-hold on a ring
    function complicationFor(type as Number, nextIsSunrise as Boolean) as Number? {
        switch (type) {
            case BODY_BATTERY: return Complications.COMPLICATION_TYPE_BODY_BATTERY;
            case STEPS:        return Complications.COMPLICATION_TYPE_STEPS;
            case SUN:          return nextIsSunrise ? Complications.COMPLICATION_TYPE_SUNRISE
                                                    : Complications.COMPLICATION_TYPE_SUNSET;
            case HEART_RATE:   return Complications.COMPLICATION_TYPE_HEART_RATE;
            case STRESS:       return Complications.COMPLICATION_TYPE_STRESS;
            case FLOORS:       return Complications.COMPLICATION_TYPE_FLOORS_CLIMBED;
            case INTENSITY:    return Complications.COMPLICATION_TYPE_INTENSITY_MINUTES;
            case CALORIES:     return Complications.COMPLICATION_TYPE_CALORIES;
            case BATTERY:      return Complications.COMPLICATION_TYPE_BATTERY;
            case SOLAR:        return Complications.COMPLICATION_TYPE_SOLAR_INPUT;
            case RECOVERY:     return Complications.COMPLICATION_TYPE_RECOVERY_TIME;
            case ALTITUDE:     return Complications.COMPLICATION_TYPE_ALTITUDE;
            case TEMPERATURE:  return Complications.COMPLICATION_TYPE_CURRENT_TEMPERATURE;
        }
        return null;
    }
}
