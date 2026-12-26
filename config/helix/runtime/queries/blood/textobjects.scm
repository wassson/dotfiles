(fn_item
  body: (_) @function.inside) @function.around

(test_item
  body: (_) @test.inside) @test.around

[
  (struct_item)
  (enum_item)
  (trait_item)
  (impl_item)
  (service_item)
  (layer_item)
] @class.around

(parameters
  ((parameter) @parameter.inside . ","? @parameter.around) @parameter.around)

(type_parameters
  ((type_parameter) @parameter.inside . ","? @parameter.around) @parameter.around)

(type_arguments
  ((_) @parameter.inside . ","? @parameter.around) @parameter.around)

((argument) @parameter.inside . ","? @parameter.around) @parameter.around

[
  (line_comment)
  (doc_comment)
] @comment.inside

[
  (line_comment)
  (doc_comment)
]+ @comment.around
