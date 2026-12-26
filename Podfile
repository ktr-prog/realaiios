platform :ios, '12.0'
use_frameworks! :linkage => :static

target 'RealAI' do
  # ONNX Runtime for the Supertonic voice
  pod 'onnxruntime-objc', '~> 1.16.0'
end

post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '12.0'
    end
  end
end
