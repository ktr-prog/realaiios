platform :ios, '12.0'
use_frameworks! :linkage => :static

target 'RealAI' do
  # ONNX Runtime 1.16 (last release for iOS 12) for the Supertonic voice.
  # tools/ort_pods.sh writes podspecs that point at a host which still serves it.
  if File.exist?('.pods/onnxruntime-c.podspec.json')
    pod 'onnxruntime-c', :podspec => '.pods/onnxruntime-c.podspec.json'
    pod 'onnxruntime-objc', :podspec => '.pods/onnxruntime-objc.podspec.json'
  else
    pod 'onnxruntime-objc', '~> 1.16.0'
  end
end

post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '12.0'
    end
  end
end
