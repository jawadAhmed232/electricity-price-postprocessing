using CSV, DataFrames, Dates, TimeZones
using Base.Filesystem: basename, splitext


# Merges the files with UTC timestamps
function safe_zoneddatetime(dt::DateTime, tz::TimeZone)
    try
        return ZonedDateTime(dt, tz)
    catch e
        if e isa TimeZones.NonExistentTimeError
            # Spring forward: skip ahead by 1 hour
            return ZonedDateTime(dt + Hour(1), tz)
        elseif e isa TimeZones.AmbiguousTimeError
            # Fall back: pick standard time (isdst = false)
            return ZonedDateTime(dt, tz, false)
        else
            rethrow(e)
        end
    end
end

function merge_forecast_with_observation_TZ(
    forecast_path::String,
    truth_path::String;
    output_path::Union{String,Nothing} = nothing
)

    println("Loading forecast from: $forecast_path")
    forecast_df = CSV.read(forecast_path, DataFrame)

    
    hour_cols = [Symbol("h$i") for i in 0:23]
    long_forecast = stack(forecast_df, hour_cols, variable_name = :Hour, value_name = :Forecast_Price)

    if eltype(long_forecast.Date) <: AbstractString
        long_forecast.Date = Date.(long_forecast.Date, dateformat"yyyy-mm-dd")
    end

    long_forecast.Hour = parse.(Int, replace.(string.(long_forecast.Hour), "h" => ""))


    naive_cet = DateTime.(long_forecast.Date) .+ Hour.(long_forecast.Hour)

    
    tz_brussels = tz"Europe/Brussels"
    zdt_brussels = [safe_zoneddatetime(dt, tz_brussels) for dt in naive_cet]

    
    zdt_utc = astimezone.(zdt_brussels, tz"UTC")

    long_forecast.Timestamp_UTC = DateTime.(zdt_utc)

    
    println("Loading observations from: $truth_path")
    obs_df = CSV.read(truth_path, DataFrame)

    if eltype(obs_df.Date) <: AbstractString
        obs_df.Timestamp_UTC = DateTime.(obs_df.Date, dateformat"m/d/y H:M")
    else
        obs_df.Timestamp_UTC = obs_df.Date
    end

        merged_df = innerjoin(
        long_forecast,
        obs_df[:, [:Timestamp_UTC, :Price]],
        on = :Timestamp_UTC
    )

   
    if output_path === nothing
        forecast_base = splitext(basename(forecast_path))[1]
        truth_base = splitext(basename(truth_path))[1]

        output_name = "merged_$(forecast_base)_WITH_$(truth_base).csv"
        output_dir = raw"C:\Users\jawad\Desktop\Professor Kazmi\Dataset for PostForecast\Jawad\Merged Data"
        output_path = joinpath(output_dir, output_name)
    end

    CSV.write(output_path, merged_df)
    println("Merged data saved to: $output_path")

    return merged_df
end







#=
merge_forecast_with_observation_TZ( 
  DNN_forecast_BE_Data_UTC_CW56_RF_daily_Exp1_['Solar', 'Wind', 'Load', 'Temp', 'Hum', 'Price_DE_LU_15min'].csv"",
  BE_Data_UTC.csv"
)
=#