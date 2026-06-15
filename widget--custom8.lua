----------------------------------------------------------------
--               Custom Autopilot Routes                      --
----------------------------------------------------------------

return {
    -- Single point example
    {
        name = {"Market 0"},
        description = "Simple run straight to Alioth market 0",
        points = {
            {
                name = {"Market 0"},
                pos = "::pos{0,2,30.4767,95.8249,223.0539}",
            },
        },
    },

    {
        name = {"Home"},
        description = "Stellar Avionics Hangar on Alioth",
        points = {
            {
                name = {"Market 0"},
                pos = "::pos{0,2,20.8346,101.2522,60.0369}",
            },
        },
    },

    

    -- Multi point example
    {
        name = {"Alioth Scenic Loop"},
        description = "Tour a few landmarks on Alioth with three waypoints.",
        points = {
            {
                name = {"Fenix City"},
                pos = "::pos{0,2,32.9571,96.3776,3311.7310}",
            },
            {
                name = {"Kanamechan Hold"},
                pos = "::pos{0,27,8.9045,21.2328,263.9163}",
            },
            {
                name = {"Renard Station"},
                pos = "::pos{0,27,3.7006,19.0248,567.5983}",
            },
        },
    },

    -- Add more as needed.
    {
        name = {"NEXUS HQ"},
        description = "Simple run straight to NEXUS HQ on Alioth.",
        points = {
            {
                name = {"NEXUS"},
                pos = "::pos{0,2,36.1789,91.5658,175.3704}",
            },
        },
    },
    {
        name = {"NEXUS AGG Tower"},
        description = "Top of NEXUS AGG Tower on Alioth.",
        points = {
            {
                name = {"NEXUS AGG"},
                pos = "::pos{0,2,36.3240,91.7440,1103.6654}",
            },
        },
    },
}
