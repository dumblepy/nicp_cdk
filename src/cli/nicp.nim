import ./nicp_functions/new_impl
import ./nicp_functions/c_headers_impl
import ./nicp_functions/development_build_impl
import ./nicp_functions/production_build_impl
import ./nicp_functions/network_impl

when isMainModule:
  import cligen
  dispatchMulti(
    [new_impl.new], [c_headers_impl.cHeaders],
    [development_build_impl.dev], [production_build_impl.build],
    [network_impl.network]
  )
