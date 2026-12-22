# Build-only lab harness using the exact same modified core and libraries as the candidate.
function(atlas_add_vector_harness)
    get_target_property(atlas_sources ${CMAKE_PROJECT_NAME} SOURCES)
    list(REMOVE_ITEM atlas_sources src/xmrig.cpp)
    get_target_property(atlas_libraries ${CMAKE_PROJECT_NAME} LINK_LIBRARIES)
    add_executable(atlas-vectors ${atlas_sources} ${ATLAS_VECTOR_HARNESS})
    target_link_libraries(atlas-vectors PRIVATE ${atlas_libraries})
endfunction()
cmake_language(DEFER CALL atlas_add_vector_harness)
