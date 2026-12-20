import org.scalajs.linker.interface.ModuleKind

enablePlugins(ScalaJSPlugin)
scalaVersion := "2.13.18"
scalaJSLinkerConfig ~= (_.withModuleKind(ModuleKind.WasmModule).withESFeatures(_.withUseWebAssembly(true)))
