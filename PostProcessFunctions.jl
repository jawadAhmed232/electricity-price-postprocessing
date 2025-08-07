using CSV, DataFrames, PostForecasts, Plots, Dates, Statistics



cls() = print("\033c")
merged_file = "merged_DNN_forecast_BE_Data_UTC_CW56_RF_daily_Exp1_['Solar', 'Wind', 'Load', 'Temp', 'Hum', 'Price_DE_LU_15min']_WITH_BE_Data_UTC.csv"

start_dt = DateTime("2024-10-01T00:00")
end_dt   = DateTime("2024-10-10T23:00")




# Re-run the postprocessing with more quantiles to include 0.05 and 0.95
function compare_crps_all_methods(
    file_path::String;
    methods::Vector{Symbol} = [:idr, :cp, :qr],
    window::Int = 56,
    quantiles::Union{Int, Vector{Float64}} = 19  # Generate 19 quantiles (0.05 to 0.95)
)
    println("Loading merged data: $file_path")
    df = CSV.read(file_path, DataFrame)

    pf = PointForecasts(df.Forecast_Price, df.Price, collect(1:nrow(df)))

    qf = Dict{Symbol, QuantForecasts}()
    scores = Dict{Symbol, Float64}()

    for m in methods
        println("Processing method: $(uppercase(string(m)))")
        try
            # If quantiles is a vector, use it directly; if int, generate equally spaced
            if quantiles isa Int
                qf[m] = point2quant(pf, method = m, window = window, quantiles = quantiles)
            else
                qf[m] = point2quant(pf, method = m, window = window, quantiles = quantiles)
            end
            scores[m] = crps(qf[m])
        catch e
            println("Failed for method $m: ", e)
            scores[m] = NaN
        end
    end

    println("Computing average forecast")
    # For averaging, need to ensure all methods have same quantile levels
    if quantiles isa Int
        qf[:ave] = paverage([qf[m] for m in methods if haskey(qf, m)], quantiles = quantiles)
    else
        qf[:ave] = paverage([qf[m] for m in methods if haskey(qf, m)])
    end
    scores[:ave] = crps(qf[:ave])

    println("\nMethod\t| CRPS")
    println("-"^22)
    for m in [methods...; :ave]
        method_str = uppercase(string(m))
        score_str = isnan(scores[m]) ? "ERROR" : string(round(scores[m], digits=4))
        println(rpad(method_str, 8), " | ", score_str)
    end

    return pf, qf, scores
end



# Plot the median score of methods against point forecast and true value on a single plot
function forecast_plot_zoomed_by_date(
    file_path::String,
    qf,
    methods::Vector{Symbol},
    start_dt::DateTime,
    end_dt::DateTime;
    timestamp_col::Symbol = :Timestamp_UTC,
    median_quantile::Float64 = 0.5
)
    df = CSV.read(file_path, DataFrame)

    # Ensure timestamp is DateTime
    if !(eltype(df[!, timestamp_col]) <: DateTime)
        df[!, timestamp_col] = DateTime.(df[!, timestamp_col])
    end

    # Get index range for given dates
    mask = (df[!, timestamp_col] .>= start_dt) .& (df[!, timestamp_col] .<= end_dt)
    time_range = findall(mask)

    if isempty(time_range)
        error("No data found for the specified date range!")
    end

    point_forecast = df.Forecast_Price
    truth = df.Price

    plt = plot(df[time_range, timestamp_col], point_forecast[time_range], label="Point Forecast", lw=1.5)
    plot!(plt, df[time_range, timestamp_col], truth[time_range], label="Observed Truth", lw=1.5, color=:black)

    for m in methods
        q_obj = qf[m]
        probs = q_obj.prob
        q_matrix = q_obj.pred

        median_idx = findfirst(x -> isapprox(x, median_quantile), probs)
        if isnothing(median_idx)
            println("Median quantile $(median_quantile) not found for $(m)")
            println("Available quantiles: $(probs)")
            continue
        end

        median_forecast = q_matrix[:, median_idx]

        n_total = nrow(df)
        n_quant = size(q_matrix, 1)
        time_idx_quant = (n_total - n_quant + 1):n_total

        valid_idx = intersect(time_range, time_idx_quant)
        offset = valid_idx .- first(time_idx_quant) .+ 1

        plot!(
            plt,
            df[valid_idx, timestamp_col],
            median_forecast[offset],
            label="Q$(median_quantile) $(uppercase(string(m)))",
            lw=1.5
        )
    end

    xlabel!("Time")
    ylabel!("Price")
    title!("Forecast vs Truth (Zoomed by Date)")
    plot!(legend=:topleft, framestyle=:box)

    display(plt)
end



function forecast_plot_with_interval(
    file_path::String,
    qf,
    methods::Vector{Symbol},
    start_dt::DateTime,
    end_dt::DateTime;
    timestamp_col::Symbol = :Timestamp_UTC,
    output_dir::String = raw"C:\Users\jawad\Desktop\Professor Kazmi\Dataset for PostForecast\Jawad",
    median_quantile::Float64 = 0.5,
    lower_quantile::Float64 = 0.1,
    upper_quantile::Float64 = 0.9
)
    df = CSV.read(file_path, DataFrame)

    # Ensure timestamp is DateTime
    if !(eltype(df[!, timestamp_col]) <: DateTime)
        df[!, timestamp_col] = DateTime.(df[!, timestamp_col])
    end

    # Get index range for given dates
    mask = (df[!, timestamp_col] .>= start_dt) .& (df[!, timestamp_col] .<= end_dt)
    time_range = findall(mask)

    if isempty(time_range)
        error("No data found for the specified date range!")
    end

    point_forecast = df.Forecast_Price
    truth = df.Price

    for m in methods
        q_obj = qf[m]
        probs = q_obj.prob
        q_matrix = q_obj.pred

        # Find indices for specified quantiles
        median_idx = findfirst(x -> isapprox(x, median_quantile), probs)
        lower_idx = findfirst(x -> isapprox(x, lower_quantile), probs)
        upper_idx = findfirst(x -> isapprox(x, upper_quantile), probs)

        if isnothing(median_idx) || isnothing(lower_idx) || isnothing(upper_idx)
            println("Required quantiles not found for $(m)")
            println("Requested: median=$(median_quantile), lower=$(lower_quantile), upper=$(upper_quantile)")
            println("Available: $(probs)")
            continue
        end

        median_forecast = q_matrix[:, median_idx]
        lower_band = q_matrix[:, lower_idx]
        upper_band = q_matrix[:, upper_idx]

        n_total = nrow(df)
        n_quant = size(q_matrix, 1)
        time_idx_quant = (n_total - n_quant + 1):n_total

        valid_idx = intersect(time_range, time_idx_quant)
        offset = valid_idx .- first(time_idx_quant) .+ 1

        plt = plot(
            df[time_range, timestamp_col], point_forecast[time_range], label="Point Forecast", lw=1.5
        )
        plot!(
            plt, df[time_range, timestamp_col], truth[time_range], label="Observed Truth",
            lw=1.5, color=:black
        )
        plot!(
            plt, df[valid_idx, timestamp_col], median_forecast[offset],
            label="Median ($(median_quantile)) $(uppercase(string(m)))", lw=1.5
        )
        plot!(
            plt, df[valid_idx, timestamp_col], lower_band[offset],
            fillrange=upper_band[offset], fillalpha=0.2,
            label="$(Int(lower_quantile*100))-$(Int(upper_quantile*100))% PI"
        )

        title!("Forecast vs Truth with Interval — $(uppercase(string(m)))")
        xlabel!("Time")
        ylabel!("Price")
        plot!(legend=:topleft, framestyle=:box)

        display(plt)

        save_path = joinpath(output_dir, "forecast_interval_$(uppercase(string(m)))_$(Int(lower_quantile*100))_$(Int(upper_quantile*100)).png")
        savefig(save_path)
        println("Saved plot for $(m) at: $save_path")
    end
end


#calculates the skill score for the crps
function compute_skill_scores(crps_scores::Dict{Symbol, Float64}, baseline::Symbol)
    if !haskey(crps_scores, baseline)
        error("Baseline method $(baseline) not found in CRPS scores.")
    end

    baseline_crps = crps_scores[baseline]
    if isnan(baseline_crps) || baseline_crps == 0
        error("Baseline CRPS is invalid (NaN or zero) — cannot compute skill scores.")
    end

    println("\nMethod\t| Skill Score (vs $(uppercase(string(baseline))))")
    println("-"^40)

    skill_scores = Dict{Symbol, Float64}()

    for (method, crps_val) in crps_scores
        if isnan(crps_val)
            skill_scores[method] = NaN
            println(rpad(uppercase(string(method)), 8), " | ERROR")
        else
            ss = 1 - (crps_val / baseline_crps)
            skill_scores[method] = round(ss, digits=4)
            println(rpad(uppercase(string(method)), 8), " | ", skill_scores[method])
        end
    end

    return skill_scores
end



# computes the quantile scores and plot them against each other
function compute_and_plot_quantile_scores(qf,
                                         methods::Vector{Symbol};
                                          save_path::Union{String, Nothing} = nothing)

    qs_all = Dict{Symbol, Dict{Float64, Float64}}()

    for m in methods
        y_true = qf[m].obs
        probs   = qf[m].prob
        q_matrix = qf[m].pred

        qs_per_quantile = Dict{Float64, Float64}()

        for prob in probs
            idx = findfirst(≈(prob), probs)
            q_forecast = q_matrix[:, idx]

            qs_per_timestep = [
                2 * ( (prob - (yt < qfct)) * (yt - qfct) )
                for (yt, qfct) in zip(y_true, q_forecast)
            ]

            qs_per_quantile[prob] = round(mean(qs_per_timestep), digits=4)
        end

        qs_all[m] = qs_per_quantile

        # Print nicely for each method
        println("\nMethod: $(uppercase(string(m)))")
        println("Quantile | QS")
        println("-"^20)
        for prob in sort(collect(keys(qs_per_quantile)))
            println(rpad("$(round(prob, digits=2))", 8), " | ", qs_per_quantile[prob])
        end
    end
    plt = plot(
        xlabel = "Quantile Level",
        ylabel = "Quantile Score",
        title = "Quantile Scores for Each Method",
        legend = :topleft,
        lw = 2,
        xticks = 0.1:0.1:0.9,
        framestyle = :box
    )
    for m in methods
        probs_sorted = sort(collect(keys(qs_all[m])))
        qs_vals = [qs_all[m][p] for p in probs_sorted]

        plot!(plt, probs_sorted, qs_vals, label = uppercase(string(m)))
    end
    display(plt)

    if save_path !== nothing
        savefig(plt, save_path)
        println("Plot saved to: $save_path")
    end
    return qs_all
end



#computes and compare the winkler scores
function compute_and_compare_winkler_scores(
    qf::Dict{Symbol, QuantForecasts},
    methods::Vector{Symbol},
    lower_q::Float64,
    upper_q::Float64
)
    # Validate inputs
    if lower_q >= upper_q
        error("Lower quantile must be less than upper quantile")
    end
    if lower_q < 0.0 || upper_q > 1.0
        error("Quantiles must be between 0 and 1")
    end
    
    println("\nMethod\t| Winkler Score ($(lower_q)-$(upper_q))")
    println("-"^40)

    winkler_scores = Dict{Symbol, Float64}()

    for m in methods
        try
            q_obj = qf[m]

            y_obs = q_obj.obs
            probs = q_obj.prob
            q_matrix = q_obj.pred

            lower_idx = findfirst(x -> isapprox(x, lower_q), probs)
            upper_idx = findfirst(x -> isapprox(x, upper_q), probs)

            if isnothing(lower_idx) || isnothing(upper_idx)
                println("Warning: Could not find exact quantile levels for method $(m)")
                println("Requested: $(lower_q), $(upper_q)")
                println("Available: $(probs)")
                winkler_scores[m] = NaN
                continue
            end

            L = q_matrix[:, lower_idx]
            U = q_matrix[:, upper_idx]

            α = upper_q - lower_q

            ws = similar(y_obs)
            for i in eachindex(y_obs)
                if L[i] <= y_obs[i] <= U[i]
                    ws[i] = U[i] - L[i]
                elseif y_obs[i] < L[i]
                    ws[i] = (U[i] - L[i]) + (2/α)*(L[i] - y_obs[i])
                else  # y_obs[i] > U[i]
                    ws[i] = (U[i] - L[i]) + (2/α)*(y_obs[i] - U[i])
                end
            end

            winkler_scores[m] = round(mean(ws), digits=4)
            println(rpad(uppercase(string(m)), 8), " | ", winkler_scores[m])

        catch e
            println("Failed for method $(m): ", e)
            winkler_scores[m] = NaN
        end
    end

    return winkler_scores
end



function check_available_quantiles(qf::Dict{Symbol, QuantForecasts})
    println("Available quantiles for each method:")
    println("-"^40)
    for (method, q_obj) in qf
        println("$(uppercase(string(method))): $(q_obj.prob)")
    end
end








#= 
quantiles = qf[:ave].prob
preds = qf[:ave].pred
obs = qf[:ave].obs

df = DataFrame(preds, :auto)
rename!(df, Symbol.("Q_" .* string.(quantiles)))
df.Observed = obs

CSV.write("C:/Users/jawad/Desktop/Professor Kazmi/Dataset for PostForecast/Jawad/QuantForecasts_AVE.csv", df)
=#