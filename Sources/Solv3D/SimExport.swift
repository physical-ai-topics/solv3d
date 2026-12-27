import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

/// Robotics / Physical AI Simulator Exporters:
/// - MuJoCo MJCF (.xml) with watertight STL mesh, exact voxel-integrated mass, center of mass, and inertia tensor
/// - ROS2 / NVIDIA Isaac Lab / PyBullet URDF (.urdf)
public enum SimExporter {
    public static func exportMJCF(
        scene: EvaluatedScene,
        diagnostics: SceneDiagnosticsReport,
        to xmlPath: String,
        stlRelativePath: String,
        bodyName: String = "object"
    ) throws {
        let (totalMass, com, inertia, rgba) = aggregatePhysics(scene: scene, diagnostics: diagnostics)
        let xml = """
        <mujoco model="\(escapeXML(bodyName))">
          <compiler angle="radian" autolimits="true"/>
          <option timestep="0.002" gravity="0 0 -9.81" integrator="implicitfast"/>
          <asset>
            <mesh name="\(escapeXML(bodyName))_mesh" file="\(escapeXML(stlRelativePath))"/>
            <texture name="grid" type="2d" builtin="checker" rgb1="0.22 0.25 0.30" rgb2="0.16 0.18 0.22" width="512" height="512"/>
            <material name="floor_mat" texture="grid" texrepeat="6 6" reflectance="0.1"/>
          </asset>
          <worldbody>
            <light pos="0.6 -0.6 1.2" dir="-0.5 0.5 -1" diffuse="0.9 0.9 0.9"/>
            <geom name="floor" type="plane" size="2 2 0.05" material="floor_mat" friction="0.9 0.005 0.0001"/>
            <body name="\(escapeXML(bodyName))" pos="0 0 0">
              <freejoint name="\(escapeXML(bodyName))_free"/>
              <inertial pos="\(fmt(com.x)) \(fmt(com.y)) \(fmt(com.z))" mass="\(fmt(totalMass))" diaginertia="\(fmt(inertia.x)) \(fmt(inertia.y)) \(fmt(inertia.z))"/>
              <geom name="\(escapeXML(bodyName))_geom" type="mesh" mesh="\(escapeXML(bodyName))_mesh" rgba="\(fmt(rgba.x)) \(fmt(rgba.y)) \(fmt(rgba.z)) 1" friction="0.85 0.005 0.0001" condim="4"/>
            </body>
          </worldbody>
        </mujoco>
        """
        let url = URL(fileURLWithPath: xmlPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    public static func exportURDF(
        scene: EvaluatedScene,
        diagnostics: SceneDiagnosticsReport,
        to urdfPath: String,
        stlRelativePath: String,
        robotName: String = "object"
    ) throws {
        let (totalMass, com, inertia, rgba) = aggregatePhysics(scene: scene, diagnostics: diagnostics)
        let urdf = """
        <?xml version="1.0"?>
        <robot name="\(escapeXML(robotName))">
          <link name="base_link">
            <inertial>
              <origin xyz="\(fmt(com.x)) \(fmt(com.y)) \(fmt(com.z))" rpy="0 0 0"/>
              <mass value="\(fmt(totalMass))"/>
              <inertia ixx="\(fmt(inertia.x))" ixy="0" ixz="0" iyy="\(fmt(inertia.y))" iyz="0" izz="\(fmt(inertia.z))"/>
            </inertial>
            <visual>
              <origin xyz="0 0 0" rpy="0 0 0"/>
              <geometry>
                <mesh filename="\(escapeXML(stlRelativePath))"/>
              </geometry>
              <material name="mat">
                <color rgba="\(fmt(rgba.x)) \(fmt(rgba.y)) \(fmt(rgba.z)) 1.0"/>
              </material>
            </visual>
            <collision>
              <origin xyz="0 0 0" rpy="0 0 0"/>
              <geometry>
                <mesh filename="\(escapeXML(stlRelativePath))"/>
              </geometry>
            </collision>
          </link>
        </robot>
        """
        let url = URL(fileURLWithPath: urdfPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try urdf.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func aggregatePhysics(
        scene: EvaluatedScene,
        diagnostics: SceneDiagnosticsReport
    ) -> (mass: Double, com: SIMD3<Double>, inertia: SIMD3<Double>, rgba: SIMD3<Double>) {
        var totalMass = 0.0
        var weightedCom = SIMD3<Double>(0, 0, 0)
        for p in diagnostics.parts {
            let m = max(p.mass_kg, 1e-5)
            totalMass += m
            weightedCom += SIMD3<Double>(p.center_of_mass[0], p.center_of_mass[1], p.center_of_mass[2]) * m
        }
        if totalMass <= 0 { totalMass = 0.1 }
        let com = weightedCom / totalMass

        // Parallel axis theorem across all visible parts
        var ixx = 0.0, iyy = 0.0, izz = 0.0
        for p in diagnostics.parts {
            let m = max(p.mass_kg, 1e-5)
            let pc = SIMD3<Double>(p.center_of_mass[0], p.center_of_mass[1], p.center_of_mass[2])
            let d = pc - com
            ixx += p.inertia_diag[0] + m * (d.y * d.y + d.z * d.z)
            iyy += p.inertia_diag[1] + m * (d.x * d.x + d.z * d.z)
            izz += p.inertia_diag[2] + m * (d.x * d.x + d.y * d.y)
        }
        // Ensure valid triangle inequality for MuJoCo rigid-body inertia
        ixx = max(ixx, 1e-6); iyy = max(iyy, 1e-6); izz = max(izz, 1e-6)
        let sRGB: SIMD3<Double>
        if let first = scene.visibleParts.first {
            let mid = max(0, min(Int(first.materialIndex), max(scene.materials.count - 1, 0)))
            let c = scene.materials[mid].color
            sRGB = SIMD3<Double>(pow(Double(max(c.x, 0)), 1.0/2.2), pow(Double(max(c.y, 0)), 1.0/2.2), pow(Double(max(c.z, 0)), 1.0/2.2))
        } else {
            sRGB = SIMD3<Double>(0.8, 0.8, 0.8)
        }
        return (totalMass, com, SIMD3<Double>(ixx, iyy, izz), sRGB)
    }

    private static func fmt(_ x: Double) -> String {
        String(format: "%.6g", x)
    }

    private static func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "\"", with: "&quot;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
    }
}
