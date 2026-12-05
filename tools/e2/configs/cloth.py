# D-NeRF starting point for the team's 4DGaussians checkout.
ModelParams = dict(
    white_background=True,
    eval=True,
)

ModelHiddenParams = dict(
    bounds=1.6,
    multires=[1, 2],
    net_width=64,
    defor_depth=0,
    plane_tv_weight=0.0001,
    time_smoothness_weight=0.01,
    l1_time_planes=0.0001,
    kplanes_config=dict(
        grid_dimensions=2,
        input_coordinate_dim=4,
        output_coordinate_dim=32,
        resolution=[64, 64, 64, 36],
    ),
)

OptimizationParams = dict(
    coarse_iterations=3_000,
    iterations=20_000,
    deformation_lr_init=0.00016,
    deformation_lr_final=0.0000016,
    grid_lr_init=0.0016,
    grid_lr_final=0.000016,
    pruning_interval=8_000,
    percent_dense=0.01,
)
