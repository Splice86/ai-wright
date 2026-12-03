# LÖVE 11.5 API index

Generated from [`love2d-community/love-api`](https://github.com/love2d-community/love-api) (`love_api.lua`, master).
Function names, signatures, types and enum constants only; descriptions stay in the upstream API/wiki.

Current online guide: [love2d-community.github.io/love-api](http://love2d-community.github.io/love-api/)

## Global functions

- `love.getVersion() -> number major, number minor, number revision, string codename`
- `love.hasDeprecationOutput() -> boolean enabled`
- `love.isVersionCompatible(string version) -> boolean compatible`
- `love.isVersionCompatible(number major, number minor, number revision) -> boolean compatible`
- `love.setDeprecationOutput(boolean enable)`

## `love.audio`

- `love.audio.getActiveEffects() -> table effects`
- `love.audio.getActiveSourceCount() -> number count`
- `love.audio.getDistanceModel() -> DistanceModel model`
- `love.audio.getDopplerScale() -> number scale`
- `love.audio.getEffect(string name) -> table settings`
- `love.audio.getMaxSceneEffects() -> number maximum`
- `love.audio.getMaxSourceEffects() -> number maximum`
- `love.audio.getOrientation() -> number fx, number fy, number fz, number ux, number uy, number uz`
- `love.audio.getPosition() -> number x, number y, number z`
- `love.audio.getRecordingDevices() -> table devices`
- `love.audio.getVelocity() -> number x, number y, number z`
- `love.audio.getVolume() -> number volume`
- `love.audio.isEffectsSupported() -> boolean supported`
- `love.audio.newQueueableSource(number samplerate, number bitdepth, number channels, number buffercount=0) -> Source source`
- `love.audio.newSource(string filename, SourceType type) -> Source source`
- `love.audio.newSource(File file, SourceType type) -> Source source`
- `love.audio.newSource(Decoder decoder, SourceType type) -> Source source`
- `love.audio.newSource(FileData data, SourceType type) -> Source source`
- `love.audio.newSource(SoundData data) -> Source source`
- `love.audio.pause() -> table Sources`
- `love.audio.pause(Source source, Source ...)`
- `love.audio.pause(table sources)`
- `love.audio.play(Source source)`
- `love.audio.play(table sources)`
- `love.audio.play(Source source1, Source source2, Source ...)`
- `love.audio.setDistanceModel(DistanceModel model)`
- `love.audio.setDopplerScale(number scale)`
- `love.audio.setEffect(string name, table settings) -> boolean success`
- `love.audio.setEffect(string name, boolean enabled=true) -> boolean success`
- `love.audio.setMixWithSystem(boolean mix) -> boolean success`
- `love.audio.setOrientation(number fx, fy, fz, number ux, uy, uz)`
- `love.audio.setPosition(number x, number y, number z)`
- `love.audio.setVelocity(number x, number y, number z)`
- `love.audio.setVolume(number volume)`
- `love.audio.stop()`
- `love.audio.stop(Source source)`
- `love.audio.stop(Source source1, Source source2, Source ...)`
- `love.audio.stop(table sources)`

### `RecordingDevice`

Supertypes: `Object`

- `RecordingDevice:getBitDepth() -> number bits`
- `RecordingDevice:getChannelCount() -> number channels`
- `RecordingDevice:getData() -> SoundData data`
- `RecordingDevice:getName() -> string name`
- `RecordingDevice:getSampleCount() -> number samples`
- `RecordingDevice:getSampleRate() -> number rate`
- `RecordingDevice:isRecording() -> boolean recording`
- `RecordingDevice:start(number samplecount, number samplerate=8000, number bitdepth=16, number channels=1) -> boolean success`
- `RecordingDevice:stop() -> SoundData data`

### `Source`

Supertypes: `Object`

- `Source:clone() -> Source source`
- `Source:getActiveEffects() -> table effects`
- `Source:getAirAbsorption() -> number amount`
- `Source:getAttenuationDistances() -> number ref, number max`
- `Source:getChannelCount() -> number channels`
- `Source:getCone() -> number innerAngle, number outerAngle, number outerVolume`
- `Source:getDirection() -> number x, number y, number z`
- `Source:getDuration(TimeUnit unit='seconds') -> number duration`
- `Source:getEffect(string name, table filtersettings={}) -> table filtersettings`
- `Source:getFilter() -> table settings`
- `Source:getFreeBufferCount() -> number buffers`
- `Source:getPitch() -> number pitch`
- `Source:getPosition() -> number x, number y, number z`
- `Source:getRolloff() -> number rolloff`
- `Source:getType() -> SourceType sourcetype`
- `Source:getVelocity() -> number x, number y, number z`
- `Source:getVolume() -> number volume`
- `Source:getVolumeLimits() -> number min, number max`
- `Source:isLooping() -> boolean loop`
- `Source:isPlaying() -> boolean playing`
- `Source:isRelative() -> boolean relative`
- `Source:pause()`
- `Source:play() -> boolean success`
- `Source:queue(SoundData sounddata) -> boolean success`
- `Source:seek(number offset, TimeUnit unit='seconds')`
- `Source:setAirAbsorption(number amount)`
- `Source:setAttenuationDistances(number ref, number max)`
- `Source:setCone(number innerAngle, number outerAngle, number outerVolume=0)`
- `Source:setDirection(number x, number y, number z)`
- `Source:setEffect(string name, boolean enable=true) -> boolean success`
- `Source:setEffect(string name, table filtersettings) -> boolean success`
- `Source:setFilter(table settings) -> boolean success`
- `Source:setFilter()`
- `Source:setLooping(boolean loop)`
- `Source:setPitch(number pitch)`
- `Source:setPosition(number x, number y, number z)`
- `Source:setRelative(boolean enable=false)`
- `Source:setRolloff(number rolloff)`
- `Source:setVelocity(number x, number y, number z)`
- `Source:setVolume(number volume)`
- `Source:setVolumeLimits(number min, number max)`
- `Source:stop()`
- `Source:tell(TimeUnit unit='seconds') -> number position`

### `DistanceModel`

`none`, `inverse`, `inverseclamped`, `linear`, `linearclamped`, `exponent`, `exponentclamped`

### `EffectType`

`chorus`, `compressor`, `distortion`, `echo`, `equalizer`, `flanger`, `reverb`, `ringmodulator`

### `EffectWaveform`

`sawtooth`, `sine`, `square`, `triangle`

### `FilterType`

`lowpass`, `highpass`, `bandpass`

### `SourceType`

`static`, `stream`, `queue`

### `TimeUnit`

`seconds`, `samples`

## `love.data`

- `love.data.compress(ContainerType container, CompressedDataFormat format, string rawstring, number level=-1) -> CompressedData or string compressedData`
- `love.data.compress(ContainerType container, CompressedDataFormat format, Data data, number level=-1) -> CompressedData or string compressedData`
- `love.data.decode(ContainerType container, EncodeFormat format, string sourceString) -> ByteData or string decoded`
- `love.data.decode(ContainerType container, EncodeFormat format, Data sourceData) -> ByteData or string decoded`
- `love.data.decompress(ContainerType container, CompressedData compressedData) -> Data or string decompressedData`
- `love.data.decompress(ContainerType container, CompressedDataFormat format, string compressedString) -> Data or string decompressedData`
- `love.data.decompress(ContainerType container, CompressedDataFormat format, Data data) -> Data or string decompressedData`
- `love.data.encode(ContainerType container, EncodeFormat format, string sourceString, number linelength=0) -> ByteData or string encoded`
- `love.data.encode(ContainerType container, EncodeFormat format, Data sourceData, number linelength=0) -> ByteData or string encoded`
- `love.data.getPackedSize(string format) -> number size`
- `love.data.hash(HashFunction hashFunction, string string) -> string rawdigest`
- `love.data.hash(HashFunction hashFunction, Data data) -> string rawdigest`
- `love.data.newByteData(string datastring) -> ByteData bytedata`
- `love.data.newByteData(Data Data, number offset=0, number size=data:getSize()) -> ByteData bytedata`
- `love.data.newByteData(number size) -> ByteData bytedata`
- `love.data.newDataView(Data data, number offset, number size) -> Data view`
- `love.data.pack(ContainerType container, string format, number or boolean or string v1, number or boolean or string ...) -> Data or string data`
- `love.data.unpack(string format, string datastring, number pos=1) -> number or boolean or string v1, number or boolean or string ..., number index`
- `love.data.unpack(string format, Data data, number pos=1) -> number or boolean or string v1, number or boolean or string ..., number index`

### `ByteData`

Supertypes: `Object`, `Data`


### `CompressedData`

Supertypes: `Data`, `Object`

- `CompressedData:getFormat() -> CompressedDataFormat format`

### `CompressedDataFormat`

`lz4`, `zlib`, `gzip`, `deflate`

### `ContainerType`

`data`, `string`

### `EncodeFormat`

`base64`, `hex`

### `HashFunction`

`md5`, `sha1`, `sha224`, `sha256`, `sha384`, `sha512`

## `love.event`

- `love.event.clear()`
- `love.event.poll() -> function i`
- `love.event.pump()`
- `love.event.push(Event n, Variant a=nil, Variant b=nil, Variant c=nil, Variant d=nil, Variant e=nil, Variant f=nil, Variant ...=nil)`
- `love.event.quit(number exitstatus=0)`
- `love.event.quit(string 'restart')`
- `love.event.wait() -> Event n, Variant a, Variant b, Variant c, Variant d, Variant e, Variant f, Variant ...`

### `Event`

`focus`, `joystickpressed`, `joystickreleased`, `keypressed`, `keyreleased`, `mousepressed`, `mousereleased`, `quit`, `resize`, `visible`, `mousefocus`, `threaderror`, `joystickadded`, `joystickremoved`, `joystickaxis`, `joystickhat`, `gamepadpressed`, `gamepadreleased`, `gamepadaxis`, `textinput`, `mousemoved`, `lowmemory`, `textedited`, `wheelmoved`, `touchpressed`, `touchreleased`, `touchmoved`, `directorydropped`, `filedropped`, `jp`, `jr`, `kp`, `kr`, `mp`, `mr`, `q`, `f`

## `love.filesystem`

- `love.filesystem.append(string name, string data, number size=all) -> boolean success, string errormsg`
- `love.filesystem.append(string name, Data data, number size=all) -> boolean success, string errormsg`
- `love.filesystem.areSymlinksEnabled() -> boolean enable`
- `love.filesystem.createDirectory(string name) -> boolean success`
- `love.filesystem.getAppdataDirectory() -> string path`
- `love.filesystem.getCRequirePath() -> string paths`
- `love.filesystem.getDirectoryItems(string dir) -> table files`
- `love.filesystem.getDirectoryItems(string dir, function callback) -> table files`
- `love.filesystem.getIdentity() -> string name`
- `love.filesystem.getInfo(string path, FileType filtertype=nil) -> table info`
- `love.filesystem.getInfo(string path, table info) -> table info`
- `love.filesystem.getInfo(string path, FileType filtertype, table info) -> table info`
- `love.filesystem.getRealDirectory(string filepath) -> string realdir`
- `love.filesystem.getRequirePath() -> string paths`
- `love.filesystem.getSaveDirectory() -> string dir`
- `love.filesystem.getSource() -> string path`
- `love.filesystem.getSourceBaseDirectory() -> string path`
- `love.filesystem.getUserDirectory() -> string path`
- `love.filesystem.getWorkingDirectory() -> string cwd`
- `love.filesystem.init(string appname)`
- `love.filesystem.isFused() -> boolean fused`
- `love.filesystem.lines(string name) -> function iterator`
- `love.filesystem.load(string name) -> function chunk, string errormsg`
- `love.filesystem.mount(string archive, string mountpoint, boolean appendToPath=false) -> boolean success`
- `love.filesystem.mount(FileData filedata, string mountpoint, boolean appendToPath=false) -> boolean success`
- `love.filesystem.mount(Data data, string archivename, string mountpoint, boolean appendToPath=false) -> boolean success`
- `love.filesystem.newFile(string filename) -> File file`
- `love.filesystem.newFile(string filename, FileMode mode) -> File file, string errorstr`
- `love.filesystem.newFileData(string contents, string name) -> FileData data`
- `love.filesystem.newFileData(Data originaldata, string name) -> FileData data`
- `love.filesystem.newFileData(string filepath) -> FileData data, string err`
- `love.filesystem.read(string name, number size=all) -> string contents, number size, nil contents, string error`
- `love.filesystem.read(ContainerType container, string name, number size=all) -> FileData or string contents, number size, nil contents, string error`
- `love.filesystem.remove(string name) -> boolean success`
- `love.filesystem.setCRequirePath(string paths)`
- `love.filesystem.setIdentity(string name)`
- `love.filesystem.setIdentity(string name)`
- `love.filesystem.setRequirePath(string paths)`
- `love.filesystem.setSource(string path)`
- `love.filesystem.setSymlinksEnabled(boolean enable)`
- `love.filesystem.unmount(string archive) -> boolean success`
- `love.filesystem.write(string name, string data, number size=all) -> boolean success, string message`
- `love.filesystem.write(string name, Data data, number size=all) -> boolean success, string message`

### `DroppedFile`

Supertypes: `File`, `Object`


### `File`

Supertypes: `Object`

- `File:close() -> boolean success`
- `File:flush() -> boolean success, string err`
- `File:getBuffer() -> BufferMode mode, number size`
- `File:getFilename() -> string filename`
- `File:getMode() -> FileMode mode`
- `File:getSize() -> number size`
- `File:isEOF() -> boolean eof`
- `File:isOpen() -> boolean open`
- `File:lines() -> function iterator`
- `File:open(FileMode mode) -> boolean ok, string err`
- `File:read(number bytes=all) -> string contents, number size`
- `File:read(ContainerType container, number bytes=all) -> FileData or string contents, number size`
- `File:seek(number pos) -> boolean success`
- `File:setBuffer(BufferMode mode, number size=0) -> boolean success, string errorstr`
- `File:tell() -> number pos`
- `File:write(string data, number size=all) -> boolean success, string err`
- `File:write(Data data, number size=all) -> boolean success, string errorstr`

### `FileData`

Supertypes: `Data`, `Object`

- `FileData:getExtension() -> string ext`
- `FileData:getFilename() -> string name`

### `BufferMode`

`none`, `line`, `full`

### `FileDecoder`

`file`, `base64`

### `FileMode`

`r`, `w`, `a`, `c`

### `FileType`

`file`, `directory`, `symlink`, `other`

## `love.font`

- `love.font.newBMFontRasterizer(ImageData imageData, string glyphs, number dpiscale=1) -> Rasterizer rasterizer`
- `love.font.newBMFontRasterizer(string fileName, string glyphs, number dpiscale=1) -> Rasterizer rasterizer`
- `love.font.newGlyphData(Rasterizer rasterizer, number glyph)`
- `love.font.newImageRasterizer(ImageData imageData, string glyphs, number extraSpacing=0, number dpiscale=1) -> Rasterizer rasterizer`
- `love.font.newRasterizer(string filename) -> Rasterizer rasterizer`
- `love.font.newRasterizer(FileData data) -> Rasterizer rasterizer`
- `love.font.newRasterizer(number size=12, HintingMode hinting='normal', number dpiscale=love.window.getDPIScale()) -> Rasterizer rasterizer`
- `love.font.newRasterizer(string fileName, number size=12, HintingMode hinting='normal', number dpiscale=love.window.getDPIScale()) -> Rasterizer rasterizer`
- `love.font.newRasterizer(FileData fileData, number size=12, HintingMode hinting='normal', number dpiscale=love.window.getDPIScale()) -> Rasterizer rasterizer`
- `love.font.newRasterizer(ImageData imageData, string glyphs, number dpiscale=1) -> Rasterizer rasterizer`
- `love.font.newRasterizer(string fileName, string glyphs, number dpiscale=1) -> Rasterizer rasterizer`
- `love.font.newTrueTypeRasterizer(number size=12, HintingMode hinting='normal', number dpiscale=love.window.getDPIScale()) -> Rasterizer rasterizer`
- `love.font.newTrueTypeRasterizer(string fileName, number size=12, HintingMode hinting='normal', number dpiscale=love.window.getDPIScale()) -> Rasterizer rasterizer`
- `love.font.newTrueTypeRasterizer(FileData fileData, number size=12, HintingMode hinting='normal', number dpiscale=love.window.getDPIScale()) -> Rasterizer rasterizer`

### `GlyphData`

Supertypes: `Data`, `Object`

- `GlyphData:getAdvance() -> number advance`
- `GlyphData:getBearing() -> number bx, number by`
- `GlyphData:getBoundingBox() -> number x, number y, number width, number height`
- `GlyphData:getDimensions() -> number width, number height`
- `GlyphData:getFormat() -> PixelFormat format`
- `GlyphData:getGlyph() -> number glyph`
- `GlyphData:getGlyphString() -> string glyph`
- `GlyphData:getHeight() -> number height`
- `GlyphData:getWidth() -> number width`

### `Rasterizer`

Supertypes: `Object`

- `Rasterizer:getAdvance() -> number advance`
- `Rasterizer:getAscent() -> number height`
- `Rasterizer:getDescent() -> number height`
- `Rasterizer:getGlyphCount() -> number count`
- `Rasterizer:getGlyphData(string glyph) -> GlyphData glyphData`
- `Rasterizer:getGlyphData(number glyphNumber) -> GlyphData glyphData`
- `Rasterizer:getHeight() -> number height`
- `Rasterizer:getLineHeight() -> number height`
- `Rasterizer:hasGlyphs(string or number glyph1, string or number ...) -> boolean hasGlyphs`

### `HintingMode`

`normal`, `light`, `mono`, `none`

## `love.graphics`

- `love.graphics.applyTransform(Transform transform)`
- `love.graphics.arc(DrawMode drawmode, number x, number y, number radius, number angle1, number angle2, number segments=10)`
- `love.graphics.arc(DrawMode drawmode, ArcType arctype, number x, number y, number radius, number angle1, number angle2, number segments=10)`
- `love.graphics.captureScreenshot(string filename)`
- `love.graphics.captureScreenshot(function callback)`
- `love.graphics.captureScreenshot(Channel channel)`
- `love.graphics.circle(DrawMode mode, number x, number y, number radius)`
- `love.graphics.circle(DrawMode mode, number x, number y, number radius, number segments)`
- `love.graphics.clear()`
- `love.graphics.clear(number r, number g, number b, number a=1, boolean clearstencil=true, boolean cleardepth=true)`
- `love.graphics.clear(table color, table ..., boolean clearstencil=true, boolean cleardepth=true)`
- `love.graphics.clear(boolean clearcolor, boolean clearstencil, boolean cleardepth)`
- `love.graphics.discard(boolean discardcolor=true, boolean discardstencil=true)`
- `love.graphics.discard(table discardcolors, boolean discardstencil=true)`
- `love.graphics.draw(Drawable drawable, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.draw(Texture texture, Quad quad, number x, number y, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.draw(Drawable drawable, Transform transform)`
- `love.graphics.draw(Texture texture, Quad quad, Transform transform)`
- `love.graphics.drawInstanced(Mesh mesh, number instancecount, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.drawInstanced(Mesh mesh, number instancecount, Transform transform)`
- `love.graphics.drawLayer(Texture texture, number layerindex, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.drawLayer(Texture texture, number layerindex, Quad quad, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.drawLayer(Texture texture, number layerindex, Transform transform)`
- `love.graphics.drawLayer(Texture texture, number layerindex, Quad quad, Transform transform)`
- `love.graphics.ellipse(DrawMode mode, number x, number y, number radiusx, number radiusy)`
- `love.graphics.ellipse(DrawMode mode, number x, number y, number radiusx, number radiusy, number segments)`
- `love.graphics.flushBatch()`
- `love.graphics.getBackgroundColor() -> number r, number g, number b, number a`
- `love.graphics.getBlendMode() -> BlendMode mode, BlendAlphaMode alphamode`
- `love.graphics.getCanvas() -> Canvas canvas`
- `love.graphics.getCanvasFormats() -> table formats`
- `love.graphics.getCanvasFormats(boolean readable) -> table formats`
- `love.graphics.getColor() -> number r, number g, number b, number a`
- `love.graphics.getColorMask() -> boolean r, boolean g, boolean b, boolean a`
- `love.graphics.getDPIScale() -> number scale`
- `love.graphics.getDefaultFilter() -> FilterMode min, FilterMode mag, number anisotropy`
- `love.graphics.getDepthMode() -> CompareMode comparemode, boolean write`
- `love.graphics.getDimensions() -> number width, number height`
- `love.graphics.getFont() -> Font font`
- `love.graphics.getFrontFaceWinding() -> VertexWinding winding`
- `love.graphics.getHeight() -> number height`
- `love.graphics.getImageFormats() -> table formats`
- `love.graphics.getLineJoin() -> LineJoin join`
- `love.graphics.getLineStyle() -> LineStyle style`
- `love.graphics.getLineWidth() -> number width`
- `love.graphics.getMeshCullMode() -> CullMode mode`
- `love.graphics.getPixelDimensions() -> number pixelwidth, number pixelheight`
- `love.graphics.getPixelHeight() -> number pixelheight`
- `love.graphics.getPixelWidth() -> number pixelwidth`
- `love.graphics.getPointSize() -> number size`
- `love.graphics.getRendererInfo() -> string name, string version, string vendor, string device`
- `love.graphics.getScissor() -> number x, number y, number width, number height`
- `love.graphics.getShader() -> Shader shader`
- `love.graphics.getStackDepth() -> number depth`
- `love.graphics.getStats() -> table stats`
- `love.graphics.getStats(table stats) -> table stats`
- `love.graphics.getStencilTest() -> CompareMode comparemode, number comparevalue`
- `love.graphics.getSupported() -> table features`
- `love.graphics.getSystemLimits() -> table limits`
- `love.graphics.getTextureTypes() -> table texturetypes`
- `love.graphics.getWidth() -> number width`
- `love.graphics.intersectScissor(number x, number y, number width, number height)`
- `love.graphics.inverseTransformPoint(number screenX, number screenY) -> number globalX, number globalY`
- `love.graphics.isActive() -> boolean active`
- `love.graphics.isGammaCorrect() -> boolean gammacorrect`
- `love.graphics.isWireframe() -> boolean wireframe`
- `love.graphics.line(number x1, number y1, number x2, number y2, number ...)`
- `love.graphics.line(table points)`
- `love.graphics.newArrayImage(table slices, table settings=nil) -> Image image`
- `love.graphics.newCanvas() -> Canvas canvas`
- `love.graphics.newCanvas(number width, number height) -> Canvas canvas`
- `love.graphics.newCanvas(number width, number height, table settings=nil) -> Canvas canvas`
- `love.graphics.newCanvas(number width, number height, number layers, table settings=nil) -> Canvas canvas`
- `love.graphics.newCubeImage(string filename, table settings=nil) -> Image image`
- `love.graphics.newCubeImage(table faces, table settings=nil) -> Image image`
- `love.graphics.newFont(string filename) -> Font font`
- `love.graphics.newFont(string filename, number size, HintingMode hinting='normal', number dpiscale=love.graphics.getDPIScale()) -> Font font`
- `love.graphics.newFont(string filename, string imagefilename) -> Font font`
- `love.graphics.newFont(number size=12, HintingMode hinting='normal', number dpiscale=love.graphics.getDPIScale()) -> Font font`
- `love.graphics.newImage(string filename, table settings=nil) -> Image image`
- `love.graphics.newImage(FileData fileData, table settings=nil) -> Image image`
- `love.graphics.newImage(ImageData imageData, table settings=nil) -> Image image`
- `love.graphics.newImage(CompressedImageData compressedImageData, table settings=nil) -> Image image`
- `love.graphics.newImageFont(string filename, string glyphs, number extraspacing=0) -> Font font`
- `love.graphics.newImageFont(ImageData imageData, string glyphs, number extraspacing=0) -> Font font`
- `love.graphics.newMesh(table vertices, MeshDrawMode mode='fan', SpriteBatchUsage usage='dynamic') -> Mesh mesh`
- `love.graphics.newMesh(number vertexcount, MeshDrawMode mode='fan', SpriteBatchUsage usage='dynamic') -> Mesh mesh`
- `love.graphics.newMesh(table vertexformat, table vertices, MeshDrawMode mode='fan', SpriteBatchUsage usage='dynamic') -> Mesh mesh`
- `love.graphics.newMesh(table vertexformat, number vertexcount, MeshDrawMode mode='fan', SpriteBatchUsage usage='dynamic') -> Mesh mesh`
- `love.graphics.newMesh(number vertexcount, Texture texture=nil, MeshDrawMode mode='fan') -> Mesh mesh`
- `love.graphics.newParticleSystem(Image image, number buffer=1000) -> ParticleSystem system`
- `love.graphics.newParticleSystem(Texture texture, number buffer=1000) -> ParticleSystem system`
- `love.graphics.newQuad(number x, number y, number width, number height, number sw, number sh) -> Quad quad`
- `love.graphics.newQuad(number x, number y, number width, number height, Texture texture) -> Quad quad`
- `love.graphics.newShader(string code) -> Shader shader`
- `love.graphics.newShader(string pixelcode, string vertexcode) -> Shader shader`
- `love.graphics.newSpriteBatch(Image image, number maxsprites=1000) -> SpriteBatch spriteBatch`
- `love.graphics.newSpriteBatch(Image image, number maxsprites=1000, SpriteBatchUsage usage='dynamic') -> SpriteBatch spriteBatch`
- `love.graphics.newSpriteBatch(Texture texture, number maxsprites=1000, SpriteBatchUsage usage='dynamic') -> SpriteBatch spriteBatch`
- `love.graphics.newText(Font font, string textstring=nil) -> Text text`
- `love.graphics.newText(Font font, table coloredtext) -> Text text`
- `love.graphics.newVideo(string filename) -> Video video`
- `love.graphics.newVideo(VideoStream videostream) -> Video video`
- `love.graphics.newVideo(string filename, table settings=nil) -> Video video`
- `love.graphics.newVideo(string filename, boolean loadaudio=nil) -> Video video`
- `love.graphics.newVideo(VideoStream videostream, boolean loadaudio=nil) -> Video video`
- `love.graphics.newVolumeImage(table layers, table settings=nil) -> Image image`
- `love.graphics.origin()`
- `love.graphics.points(number x, number y, number ...)`
- `love.graphics.points(table points)`
- `love.graphics.points(table points)`
- `love.graphics.polygon(DrawMode mode, number ...)`
- `love.graphics.polygon(DrawMode mode, table vertices)`
- `love.graphics.pop()`
- `love.graphics.present()`
- `love.graphics.print(string text, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.print(table coloredtext, number x=0, number y=0, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.print(string text, Transform transform)`
- `love.graphics.print(table coloredtext, Transform transform)`
- `love.graphics.print(string text, Font font, Transform transform)`
- `love.graphics.print(table coloredtext, Font font, Transform transform)`
- `love.graphics.printf(string text, number x, number y, number limit, AlignMode align='left', number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.printf(string text, Font font, number x, number y, number limit, AlignMode align='left', number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.printf(string text, Transform transform, number limit, AlignMode align='left')`
- `love.graphics.printf(string text, Font font, Transform transform, number limit, AlignMode align='left')`
- `love.graphics.printf(table coloredtext, number x, number y, number limit, AlignMode align, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.printf(table coloredtext, Font font, number x, number y, number limit, AlignMode align='left', number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `love.graphics.printf(table coloredtext, Transform transform, number limit, AlignMode align='left')`
- `love.graphics.printf(table coloredtext, Font font, Transform transform, number limit, AlignMode align='left')`
- `love.graphics.push()`
- `love.graphics.push(StackType stack)`
- `love.graphics.rectangle(DrawMode mode, number x, number y, number width, number height)`
- `love.graphics.rectangle(DrawMode mode, number x, number y, number width, number height, number rx, number ry=rx, number segments=nil)`
- `love.graphics.replaceTransform(Transform transform)`
- `love.graphics.reset()`
- `love.graphics.rotate(number angle)`
- `love.graphics.scale(number sx, number sy=sx)`
- `love.graphics.setBackgroundColor(number red, number green, number blue, number alpha=1)`
- `love.graphics.setBackgroundColor(table rgba)`
- `love.graphics.setBlendMode(BlendMode mode)`
- `love.graphics.setBlendMode(BlendMode mode, BlendAlphaMode alphamode='alphamultiply')`
- `love.graphics.setCanvas(Canvas canvas, number mipmap=1)`
- `love.graphics.setCanvas()`
- `love.graphics.setCanvas(Canvas canvas1, Canvas canvas2, Canvas ...)`
- `love.graphics.setCanvas(Canvas canvas, number slice, number mipmap=1)`
- `love.graphics.setCanvas(table setup)`
- `love.graphics.setColor(number red, number green, number blue, number alpha=1)`
- `love.graphics.setColor(table rgba)`
- `love.graphics.setColorMask(boolean red, boolean green, boolean blue, boolean alpha)`
- `love.graphics.setColorMask()`
- `love.graphics.setDefaultFilter(FilterMode min, FilterMode mag=min, number anisotropy=1)`
- `love.graphics.setDepthMode(CompareMode comparemode, boolean write)`
- `love.graphics.setDepthMode()`
- `love.graphics.setFont(Font font)`
- `love.graphics.setFrontFaceWinding(VertexWinding winding)`
- `love.graphics.setLineJoin(LineJoin join)`
- `love.graphics.setLineStyle(LineStyle style)`
- `love.graphics.setLineWidth(number width)`
- `love.graphics.setMeshCullMode(CullMode mode)`
- `love.graphics.setNewFont(number size=12) -> Font font`
- `love.graphics.setNewFont(string filename, number size=12) -> Font font`
- `love.graphics.setNewFont(File file, number size=12) -> Font font`
- `love.graphics.setNewFont(Data data, number size=12) -> Font font`
- `love.graphics.setNewFont(Rasterizer rasterizer) -> Font font`
- `love.graphics.setPointSize(number size)`
- `love.graphics.setScissor(number x, number y, number width, number height)`
- `love.graphics.setScissor()`
- `love.graphics.setShader(Shader shader)`
- `love.graphics.setShader()`
- `love.graphics.setStencilTest(CompareMode comparemode, number comparevalue)`
- `love.graphics.setStencilTest()`
- `love.graphics.setWireframe(boolean enable)`
- `love.graphics.shear(number kx, number ky)`
- `love.graphics.stencil(function stencilfunction, StencilAction action='replace', number value=1, boolean keepvalues=false)`
- `love.graphics.transformPoint(number globalX, number globalY) -> number screenX, number screenY`
- `love.graphics.translate(number dx, number dy)`
- `love.graphics.validateShader(boolean gles, string code) -> boolean status, string message`
- `love.graphics.validateShader(boolean gles, string pixelcode, string vertexcode) -> boolean status, string message`

### `Canvas`

Supertypes: `Texture`, `Drawable`, `Object`

- `Canvas:generateMipmaps()`
- `Canvas:getMSAA() -> number samples`
- `Canvas:getMipmapMode() -> MipmapMode mode`
- `Canvas:newImageData() -> ImageData data`
- `Canvas:newImageData(number slice, number mipmap=1, number x, number y, number width, number height) -> ImageData data`
- `Canvas:renderTo(function func, any ...)`

### `Drawable`

Supertypes: `Object`


### `Font`

Supertypes: `Object`

- `Font:getAscent() -> number ascent`
- `Font:getBaseline() -> number baseline`
- `Font:getDPIScale() -> number dpiscale`
- `Font:getDescent() -> number descent`
- `Font:getFilter() -> FilterMode min, FilterMode mag, number anisotropy`
- `Font:getHeight() -> number height`
- `Font:getKerning(string leftchar, string rightchar) -> number kerning`
- `Font:getKerning(number leftglyph, number rightglyph) -> number kerning`
- `Font:getLineHeight() -> number height`
- `Font:getWidth(string text) -> number width`
- `Font:getWrap(string text, number wraplimit) -> number width, table wrappedtext`
- `Font:getWrap(table coloredtext, number wraplimit) -> number width, table wrappedtext`
- `Font:hasGlyphs(string text) -> boolean hasglyph`
- `Font:hasGlyphs(string character1, string character2) -> boolean hasglyph`
- `Font:hasGlyphs(number codepoint1, number codepoint2) -> boolean hasglyph`
- `Font:setFallbacks(Font fallbackfont1, Font ...)`
- `Font:setFilter(FilterMode min, FilterMode mag, number anisotropy=1)`
- `Font:setLineHeight(number height)`

### `Image`

Supertypes: `Texture`, `Drawable`, `Object`

- `Image:isCompressed() -> boolean compressed`
- `Image:isFormatLinear() -> boolean linear`
- `Image:replacePixels(ImageData data, number slice=1, number mipmap=1, number x=0, number y=0, boolean reloadmipmaps=false)`

### `Mesh`

Supertypes: `Drawable`, `Object`

- `Mesh:attachAttribute(string name, Mesh mesh)`
- `Mesh:attachAttribute(string name, Mesh mesh, VertexAttributeStep step='pervertex', string attachname=name)`
- `Mesh:detachAttribute(string name) -> boolean success`
- `Mesh:flush()`
- `Mesh:getDrawMode() -> MeshDrawMode mode`
- `Mesh:getDrawRange() -> number min, number max`
- `Mesh:getTexture() -> Texture texture`
- `Mesh:getVertex(number index) -> number attributecomponent, number ...`
- `Mesh:getVertex(number index) -> number x, number y, number u, number v, number r, number g, number b, number a`
- `Mesh:getVertexAttribute(number vertexindex, number attributeindex) -> number value1, number value2, number ...`
- `Mesh:getVertexCount() -> number count`
- `Mesh:getVertexFormat() -> table format`
- `Mesh:getVertexMap() -> table map`
- `Mesh:isAttributeEnabled(string name) -> boolean enabled`
- `Mesh:setAttributeEnabled(string name, boolean enable)`
- `Mesh:setDrawMode(MeshDrawMode mode)`
- `Mesh:setDrawRange(number start, number count)`
- `Mesh:setDrawRange()`
- `Mesh:setTexture(Texture texture)`
- `Mesh:setTexture()`
- `Mesh:setVertex(number index, number attributecomponent, number ...)`
- `Mesh:setVertex(number index, table vertex)`
- `Mesh:setVertex(number index, number x, number y, number u, number v, number r=1, number g=1, number b=1, number a=1)`
- `Mesh:setVertex(number index, table vertex)`
- `Mesh:setVertexAttribute(number vertexindex, number attributeindex, number value1, number value2, number ...)`
- `Mesh:setVertexMap(table map)`
- `Mesh:setVertexMap(number vi1, number vi2, number vi3)`
- `Mesh:setVertexMap(Data data, IndexDataType datatype)`
- `Mesh:setVertices(table vertices, number startvertex=1, number count=all)`
- `Mesh:setVertices(Data data, number startvertex=1)`
- `Mesh:setVertices(table vertices)`

### `ParticleSystem`

Supertypes: `Drawable`, `Object`

- `ParticleSystem:clone() -> ParticleSystem particlesystem`
- `ParticleSystem:emit(number numparticles)`
- `ParticleSystem:getBufferSize() -> number size`
- `ParticleSystem:getColors() -> number r1, number g1, number b1, number a1, number r2, number g2, number b2, number a2, number r8, number g8, number b8, number a8`
- `ParticleSystem:getCount() -> number count`
- `ParticleSystem:getDirection() -> number direction`
- `ParticleSystem:getEmissionArea() -> AreaSpreadDistribution distribution, number dx, number dy, number angle, boolean directionRelativeToCenter`
- `ParticleSystem:getEmissionRate() -> number rate`
- `ParticleSystem:getEmitterLifetime() -> number life`
- `ParticleSystem:getInsertMode() -> ParticleInsertMode mode`
- `ParticleSystem:getLinearAcceleration() -> number xmin, number ymin, number xmax, number ymax`
- `ParticleSystem:getLinearDamping() -> number min, number max`
- `ParticleSystem:getOffset() -> number ox, number oy`
- `ParticleSystem:getParticleLifetime() -> number min, number max`
- `ParticleSystem:getPosition() -> number x, number y`
- `ParticleSystem:getQuads() -> table quads`
- `ParticleSystem:getRadialAcceleration() -> number min, number max`
- `ParticleSystem:getRotation() -> number min, number max`
- `ParticleSystem:getSizeVariation() -> number variation`
- `ParticleSystem:getSizes() -> number size1, number size2, number size8`
- `ParticleSystem:getSpeed() -> number min, number max`
- `ParticleSystem:getSpin() -> number min, number max, number variation`
- `ParticleSystem:getSpinVariation() -> number variation`
- `ParticleSystem:getSpread() -> number spread`
- `ParticleSystem:getTangentialAcceleration() -> number min, number max`
- `ParticleSystem:getTexture() -> Texture texture`
- `ParticleSystem:hasRelativeRotation() -> boolean enable`
- `ParticleSystem:isActive() -> boolean active`
- `ParticleSystem:isPaused() -> boolean paused`
- `ParticleSystem:isStopped() -> boolean stopped`
- `ParticleSystem:moveTo(number x, number y)`
- `ParticleSystem:pause()`
- `ParticleSystem:reset()`
- `ParticleSystem:setBufferSize(number size)`
- `ParticleSystem:setColors(number r1, number g1, number b1, number a1=1, number ...)`
- `ParticleSystem:setColors(table rgba1, table ...)`
- `ParticleSystem:setDirection(number direction)`
- `ParticleSystem:setEmissionArea(AreaSpreadDistribution distribution, number dx, number dy, number angle=0, boolean directionRelativeToCenter=false)`
- `ParticleSystem:setEmissionRate(number rate)`
- `ParticleSystem:setEmitterLifetime(number life)`
- `ParticleSystem:setInsertMode(ParticleInsertMode mode)`
- `ParticleSystem:setLinearAcceleration(number xmin, number ymin, number xmax=xmin, number ymax=ymin)`
- `ParticleSystem:setLinearDamping(number min, number max=min)`
- `ParticleSystem:setOffset(number x, number y)`
- `ParticleSystem:setParticleLifetime(number min, number max=min)`
- `ParticleSystem:setPosition(number x, number y)`
- `ParticleSystem:setQuads(Quad quad1, Quad ...)`
- `ParticleSystem:setQuads(table quads)`
- `ParticleSystem:setRadialAcceleration(number min, number max=min)`
- `ParticleSystem:setRelativeRotation(boolean enable)`
- `ParticleSystem:setRotation(number min, number max=min)`
- `ParticleSystem:setSizeVariation(number variation)`
- `ParticleSystem:setSizes(number size1, number size2=nil, number size8=nil)`
- `ParticleSystem:setSpeed(number min, number max=min)`
- `ParticleSystem:setSpin(number min, number max=min)`
- `ParticleSystem:setSpinVariation(number variation)`
- `ParticleSystem:setSpread(number spread)`
- `ParticleSystem:setTangentialAcceleration(number min, number max=min)`
- `ParticleSystem:setTexture(Texture texture)`
- `ParticleSystem:start()`
- `ParticleSystem:stop()`
- `ParticleSystem:update(number dt)`

### `Quad`

Supertypes: `Object`

- `Quad:getTextureDimensions() -> number sw, number sh`
- `Quad:getViewport() -> number x, number y, number w, number h`
- `Quad:setViewport(number x, number y, number w, number h, number sw=nil, number sh=nil)`

### `Shader`

Supertypes: `Object`

- `Shader:getWarnings() -> string warnings`
- `Shader:hasUniform(string name) -> boolean hasuniform`
- `Shader:send(string name, number number, number ...)`
- `Shader:send(string name, table vector, table ...)`
- `Shader:send(string name, table matrix, table ...)`
- `Shader:send(string name, Texture texture)`
- `Shader:send(string name, boolean boolean, boolean ...)`
- `Shader:send(string name, MatrixLayout matrixlayout, table matrix, table ...)`
- `Shader:send(string name, Data data, number offset=0, number size=all)`
- `Shader:send(string name, Data data, MatrixLayout matrixlayout, number offset=0, number size=all)`
- `Shader:send(string name, MatrixLayout matrixlayout, Data data, number offset=0, number size=all)`
- `Shader:sendColor(string name, table color, table ...)`

### `SpriteBatch`

Supertypes: `Drawable`, `Object`

- `SpriteBatch:add(number x, number y, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number id`
- `SpriteBatch:add(Quad quad, number x, number y, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number id`
- `SpriteBatch:addLayer(number layerindex, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number spriteindex`
- `SpriteBatch:addLayer(number layerindex, Quad quad, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number spriteindex`
- `SpriteBatch:addLayer(number layerindex, Transform transform) -> number spriteindex`
- `SpriteBatch:addLayer(number layerindex, Quad quad, Transform transform) -> number spriteindex`
- `SpriteBatch:attachAttribute(string name, Mesh mesh)`
- `SpriteBatch:clear()`
- `SpriteBatch:flush()`
- `SpriteBatch:getBufferSize() -> number size`
- `SpriteBatch:getColor() -> number r, number g, number b, number a`
- `SpriteBatch:getCount() -> number count`
- `SpriteBatch:getTexture() -> Texture texture`
- `SpriteBatch:set(number spriteindex, number x, number y, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `SpriteBatch:set(number spriteindex, Quad quad, number x, number y, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `SpriteBatch:setColor(number r, number g, number b, number a=1)`
- `SpriteBatch:setColor()`
- `SpriteBatch:setDrawRange(number start, number count)`
- `SpriteBatch:setDrawRange()`
- `SpriteBatch:setLayer(number spriteindex, number layerindex, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `SpriteBatch:setLayer(number spriteindex, number layerindex, Quad quad, number x=0, number y=0, number r=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0)`
- `SpriteBatch:setLayer(number spriteindex, number layerindex, Transform transform)`
- `SpriteBatch:setLayer(number spriteindex, number layerindex, Quad quad, Transform transform)`
- `SpriteBatch:setTexture(Texture texture)`

### `Text`

Supertypes: `Drawable`, `Object`

- `Text:add(string textstring, number x=0, number y=0, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number index`
- `Text:add(table coloredtext, number x=0, number y=0, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number index`
- `Text:addf(string textstring, number wraplimit, AlignMode align, number x, number y, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number index`
- `Text:addf(table coloredtext, number wraplimit, AlignMode align, number x, number y, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> number index`
- `Text:clear()`
- `Text:getDimensions() -> number width, number height`
- `Text:getDimensions(number index) -> number width, number height`
- `Text:getFont() -> Font font`
- `Text:getHeight() -> number  height `
- `Text:getHeight(number index) -> number height`
- `Text:getWidth() -> number width`
- `Text:getWidth(number index) -> number width`
- `Text:set(string textstring)`
- `Text:set(table coloredtext)`
- `Text:setFont(Font font)`
- `Text:setf(string textstring, number wraplimit, AlignMode align)`
- `Text:setf(table coloredtext, number wraplimit, AlignMode align)`

### `Texture`

Supertypes: `Drawable`, `Object`

- `Texture:getDPIScale() -> number dpiscale`
- `Texture:getDepth() -> number depth`
- `Texture:getDepthSampleMode() -> CompareMode compare`
- `Texture:getDimensions() -> number width, number height`
- `Texture:getFilter() -> FilterMode min, FilterMode mag, number anisotropy`
- `Texture:getFormat() -> PixelFormat format`
- `Texture:getHeight() -> number height`
- `Texture:getLayerCount() -> number layers`
- `Texture:getMipmapCount() -> number mipmaps`
- `Texture:getMipmapFilter() -> FilterMode mode, number sharpness`
- `Texture:getPixelDimensions() -> number pixelwidth, number pixelheight`
- `Texture:getPixelHeight() -> number pixelheight`
- `Texture:getPixelWidth() -> number pixelwidth`
- `Texture:getTextureType() -> TextureType texturetype`
- `Texture:getWidth() -> number width`
- `Texture:getWrap() -> WrapMode horiz, WrapMode vert, WrapMode depth`
- `Texture:isReadable() -> boolean readable`
- `Texture:setDepthSampleMode(CompareMode compare)`
- `Texture:setFilter(FilterMode min, FilterMode mag=min, number anisotropy=1)`
- `Texture:setMipmapFilter(FilterMode filtermode, number sharpness=0)`
- `Texture:setMipmapFilter()`
- `Texture:setWrap(WrapMode horiz, WrapMode vert=horiz, WrapMode depth=horiz)`

### `Video`

Supertypes: `Drawable`, `Object`

- `Video:getDimensions() -> number width, number height`
- `Video:getFilter() -> FilterMode min, FilterMode mag, number anisotropy`
- `Video:getHeight() -> number height`
- `Video:getSource() -> Source source`
- `Video:getStream() -> VideoStream stream`
- `Video:getWidth() -> number width`
- `Video:isPlaying() -> boolean playing`
- `Video:pause()`
- `Video:play()`
- `Video:rewind()`
- `Video:seek(number offset)`
- `Video:setFilter(FilterMode min, FilterMode mag, number anisotropy=1)`
- `Video:setSource(Source source=nil)`
- `Video:tell() -> number seconds`

### `AlignMode`

`center`, `left`, `right`, `justify`

### `ArcType`

`pie`, `open`, `closed`

### `AreaSpreadDistribution`

`uniform`, `normal`, `ellipse`, `borderellipse`, `borderrectangle`, `none`

### `BlendAlphaMode`

`alphamultiply`, `premultiplied`

### `BlendMode`

`alpha`, `replace`, `screen`, `add`, `subtract`, `multiply`, `lighten`, `darken`, `additive`, `subtractive`, `multiplicative`, `premultiplied`

### `CompareMode`

`equal`, `notequal`, `less`, `lequal`, `gequal`, `greater`, `never`, `always`

### `CullMode`

`back`, `front`, `none`

### `DrawMode`

`fill`, `line`

### `FilterMode`

`linear`, `nearest`

### `GraphicsFeature`

`clampzero`, `lighten`, `multicanvasformats`, `glsl3`, `instancing`, `fullnpot`, `pixelshaderhighp`, `shaderderivatives`

### `GraphicsLimit`

`pointsize`, `texturesize`, `multicanvas`, `canvasmsaa`, `texturelayers`, `volumetexturesize`, `cubetexturesize`, `anisotropy`

### `IndexDataType`

`uint16`, `uint32`

### `LineJoin`

`miter`, `none`, `bevel`

### `LineStyle`

`rough`, `smooth`

### `MeshDrawMode`

`fan`, `strip`, `triangles`, `points`

### `MipmapMode`

`none`, `auto`, `manual`

### `ParticleInsertMode`

`top`, `bottom`, `random`

### `SpriteBatchUsage`

`dynamic`, `static`, `stream`

### `StackType`

`transform`, `all`

### `StencilAction`

`replace`, `increment`, `decrement`, `incrementwrap`, `decrementwrap`, `invert`

### `TextureType`

`2d`, `array`, `cube`, `volume`

### `VertexAttributeStep`

`pervertex`, `perinstance`

### `VertexWinding`

`cw`, `ccw`

### `WrapMode`

`clamp`, `repeat`, `mirroredrepeat`, `clampzero`

## `love.image`

- `love.image.isCompressed(string filename) -> boolean compressed`
- `love.image.isCompressed(FileData fileData) -> boolean compressed`
- `love.image.newCompressedData(string filename) -> CompressedImageData compressedImageData`
- `love.image.newCompressedData(FileData fileData) -> CompressedImageData compressedImageData`
- `love.image.newImageData(number width, number height) -> ImageData imageData`
- `love.image.newImageData(number width, number height, PixelFormat format='rgba8', string data=nil) -> ImageData imageData`
- `love.image.newImageData(number width, number height, string data) -> ImageData imageData`
- `love.image.newImageData(string filename) -> ImageData imageData`
- `love.image.newImageData(FileData filedata) -> ImageData imageData`

### `CompressedImageData`

Supertypes: `Data`, `Object`

- `CompressedImageData:getDimensions() -> number width, number height`
- `CompressedImageData:getDimensions(number level) -> number width, number height`
- `CompressedImageData:getFormat() -> CompressedImageFormat format`
- `CompressedImageData:getHeight() -> number height`
- `CompressedImageData:getHeight(number level) -> number height`
- `CompressedImageData:getMipmapCount() -> number mipmaps`
- `CompressedImageData:getWidth() -> number width`
- `CompressedImageData:getWidth(number level) -> number width`

### `ImageData`

Supertypes: `Data`, `Object`

- `ImageData:encode(ImageFormat format, string filename=nil) -> FileData filedata`
- `ImageData:encode(string outFile)`
- `ImageData:encode(string outFile, ImageFormat format)`
- `ImageData:getDimensions() -> number width, number height`
- `ImageData:getHeight() -> number height`
- `ImageData:getPixel(number x, number y) -> number r, number g, number b, number a`
- `ImageData:getWidth() -> number width`
- `ImageData:mapPixel(function pixelFunction, number x=0, number y=0, number width=ImageData:getWidth(), number height=ImageData:getHeight())`
- `ImageData:paste(ImageData source, number dx, number dy, number sx, number sy, number sw, number sh)`
- `ImageData:setPixel(number x, number y, number r, number g, number b, number a)`
- `ImageData:setPixel(number x, number y, table color)`
- `ImageData:getFormat() -> PixelFormat format`

### `CompressedImageFormat`

`DXT1`, `DXT3`, `DXT5`, `BC4`, `BC4s`, `BC5`, `BC5s`, `BC6h`, `BC6hs`, `BC7`, `ETC1`, `ETC2rgb`, `ETC2rgba`, `ETC2rgba1`, `EACr`, `EACrs`, `EACrg`, `EACrgs`, `PVR1rgb2`, `PVR1rgb4`, `PVR1rgba2`, `PVR1rgba4`, `ASTC4x4`, `ASTC5x4`, `ASTC5x5`, `ASTC6x5`, `ASTC6x6`, `ASTC8x5`, `ASTC8x6`, `ASTC8x8`, `ASTC10x5`, `ASTC10x6`, `ASTC10x8`, `ASTC10x10`, `ASTC12x10`, `ASTC12x12`

### `ImageFormat`

`tga`, `png`, `jpg`, `bmp`

### `PixelFormat`

`unknown`, `normal`, `hdr`, `r8`, `rg8`, `rgba8`, `srgba8`, `r16`, `rg16`, `rgba16`, `r16f`, `rg16f`, `rgba16f`, `r32f`, `rg32f`, `rgba32f`, `la8`, `rgba4`, `rgb5a1`, `rgb565`, `rgb10a2`, `rg11b10f`, `stencil8`, `depth16`, `depth24`, `depth32f`, `depth24stencil8`, `depth32fstencil8`, `DXT1`, `DXT3`, `DXT5`, `BC4`, `BC4s`, `BC5`, `BC5s`, `BC6h`, `BC6hs`, `BC7`, `ETC1`, `ETC2rgb`, `ETC2rgba`, `ETC2rgba1`, `EACr`, `EACrs`, `EACrg`, `EACrgs`, `PVR1rgb2`, `PVR1rgb4`, `PVR1rgba2`, `PVR1rgba4`, `ASTC4x4`, `ASTC5x4`, `ASTC5x5`, `ASTC6x5`, `ASTC6x6`, `ASTC8x5`, `ASTC8x6`, `ASTC8x8`, `ASTC10x5`, `ASTC10x6`, `ASTC10x8`, `ASTC10x10`, `ASTC12x10`, `ASTC12x12`

## `love.joystick`

- `love.joystick.getGamepadMappingString(string guid) -> string mappingstring`
- `love.joystick.getJoystickCount() -> number joystickcount`
- `love.joystick.getJoysticks() -> table joysticks`
- `love.joystick.loadGamepadMappings(string filename)`
- `love.joystick.loadGamepadMappings(string mappings)`
- `love.joystick.saveGamepadMappings(string filename) -> string mappings`
- `love.joystick.saveGamepadMappings() -> string mappings`
- `love.joystick.setGamepadMapping(string guid, GamepadButton button, JoystickInputType inputtype, number inputindex, JoystickHat hatdir=nil) -> boolean success`
- `love.joystick.setGamepadMapping(string guid, GamepadAxis axis, JoystickInputType inputtype, number inputindex, JoystickHat hatdir=nil) -> boolean success`

### `Joystick`

Supertypes: `Object`

- `Joystick:getAxes() -> number axisDir1, number axisDir2, number axisDirN`
- `Joystick:getAxis(number axis) -> number direction`
- `Joystick:getAxisCount() -> number axes`
- `Joystick:getButtonCount() -> number buttons`
- `Joystick:getDeviceInfo() -> number vendorID, number productID, number productVersion`
- `Joystick:getGUID() -> string guid`
- `Joystick:getGamepadAxis(GamepadAxis axis) -> number direction`
- `Joystick:getGamepadMapping(GamepadAxis axis) -> JoystickInputType inputtype, number inputindex, JoystickHat hatdirection`
- `Joystick:getGamepadMapping(GamepadButton button) -> JoystickInputType inputtype, number inputindex, JoystickHat hatdirection`
- `Joystick:getGamepadMappingString() -> string mappingstring`
- `Joystick:getHat(number hat) -> JoystickHat direction`
- `Joystick:getHatCount() -> number hats`
- `Joystick:getID() -> number id, number instanceid`
- `Joystick:getName() -> string name`
- `Joystick:getVibration() -> number left, number right`
- `Joystick:isConnected() -> boolean connected`
- `Joystick:isDown(number buttonN) -> boolean anyDown`
- `Joystick:isGamepad() -> boolean isgamepad`
- `Joystick:isGamepadDown(GamepadButton buttonN) -> boolean anyDown`
- `Joystick:isVibrationSupported() -> boolean supported`
- `Joystick:setVibration(number left, number right) -> boolean success`
- `Joystick:setVibration() -> boolean success`
- `Joystick:setVibration(number left, number right, number duration=-1) -> boolean success`

### `GamepadAxis`

`leftx`, `lefty`, `rightx`, `righty`, `triggerleft`, `triggerright`

### `GamepadButton`

`a`, `b`, `x`, `y`, `back`, `guide`, `start`, `leftstick`, `rightstick`, `leftshoulder`, `rightshoulder`, `dpup`, `dpdown`, `dpleft`, `dpright`

### `JoystickHat`

`c`, `d`, `l`, `ld`, `lu`, `r`, `rd`, `ru`, `u`

### `JoystickInputType`

`axis`, `button`, `hat`

## `love.keyboard`

- `love.keyboard.getKeyFromScancode(Scancode scancode) -> KeyConstant key`
- `love.keyboard.getScancodeFromKey(KeyConstant key) -> Scancode scancode`
- `love.keyboard.hasKeyRepeat() -> boolean enabled`
- `love.keyboard.hasScreenKeyboard() -> boolean supported`
- `love.keyboard.hasTextInput() -> boolean enabled`
- `love.keyboard.isDown(KeyConstant key) -> boolean down`
- `love.keyboard.isDown(KeyConstant key, KeyConstant ...) -> boolean anyDown`
- `love.keyboard.isDown(table keys) -> boolean anyDown`
- `love.keyboard.isScancodeDown(Scancode scancode, Scancode ...) -> boolean down`
- `love.keyboard.setKeyRepeat(boolean enable)`
- `love.keyboard.setTextInput(boolean enable)`
- `love.keyboard.setTextInput(boolean enable, number x, number y, number w, number h)`

### `KeyConstant`

`a`, `b`, `c`, `d`, `e`, `f`, `g`, `h`, `i`, `j`, `k`, `l`, `m`, `n`, `o`, `p`, `q`, `r`, `s`, `t`, `u`, `v`, `w`, `x`, `y`, `z`, `0`, `1`, `2`, `3`, `4`, `5`, `6`, `7`, `8`, `9`, `space`, `!`, `"`, `#`, `$`, `&`, `'`, `(`, `)`, `*`, `+`, `,`, `-`, `.`, `/`, `:`, `;`, `<`, `=`, `>`, `?`, `@`, `[`, `\`, `]`, `^`, `_`, ```, `kp0`, `kp1`, `kp2`, `kp3`, `kp4`, `kp5`, `kp6`, `kp7`, `kp8`, `kp9`, `kp.`, `kp/`, `kp*`, `kp-`, `kp+`, `kpenter`, `kp=`, `up`, `down`, `right`, `left`, `home`, `end`, `pageup`, `pagedown`, `insert`, `backspace`, `tab`, `clear`, `return`, `delete`, `f1`, `f2`, `f3`, `f4`, `f5`, `f6`, `f7`, `f8`, `f9`, `f10`, `f11`, `f12`, `f13`, `f14`, `f15`, `numlock`, `capslock`, `scrollock`, `rshift`, `lshift`, `rctrl`, `lctrl`, `ralt`, `lalt`, `rmeta`, `lmeta`, `lsuper`, `rsuper`, `mode`, `compose`, `pause`, `escape`, `help`, `print`, `sysreq`, `break`, `menu`, `power`, `euro`, `undo`, `www`, `mail`, `calculator`, `appsearch`, `apphome`, `appback`, `appforward`, `apprefresh`, `appbookmarks`

### `Scancode`

`a`, `b`, `c`, `d`, `e`, `f`, `g`, `h`, `i`, `j`, `k`, `l`, `m`, `n`, `o`, `p`, `q`, `r`, `s`, `t`, `u`, `v`, `w`, `x`, `y`, `z`, `1`, `2`, `3`, `4`, `5`, `6`, `7`, `8`, `9`, `0`, `return`, `escape`, `backspace`, `tab`, `space`, `-`, `=`, `[`, `]`, `\`, `nonus#`, `;`, `'`, ```, `,`, `.`, `/`, `capslock`, `f1`, `f2`, `f3`, `f4`, `f5`, `f6`, `f7`, `f8`, `f9`, `f10`, `f11`, `f12`, `f13`, `f14`, `f15`, `f16`, `f17`, `f18`, `f19`, `f20`, `f21`, `f22`, `f23`, `f24`, `lctrl`, `lshift`, `lalt`, `lgui`, `rctrl`, `rshift`, `ralt`, `rgui`, `printscreen`, `scrolllock`, `pause`, `insert`, `home`, `numlock`, `pageup`, `delete`, `end`, `pagedown`, `right`, `left`, `down`, `up`, `nonusbackslash`, `application`, `execute`, `help`, `menu`, `select`, `stop`, `again`, `undo`, `cut`, `copy`, `paste`, `find`, `kp/`, `kp*`, `kp-`, `kp+`, `kp=`, `kpenter`, `kp1`, `kp2`, `kp3`, `kp4`, `kp5`, `kp6`, `kp7`, `kp8`, `kp9`, `kp0`, `kp.`, `international1`, `international2`, `international3`, `international4`, `international5`, `international6`, `international7`, `international8`, `international9`, `lang1`, `lang2`, `lang3`, `lang4`, `lang5`, `mute`, `volumeup`, `volumedown`, `audionext`, `audioprev`, `audiostop`, `audioplay`, `audiomute`, `mediaselect`, `www`, `mail`, `calculator`, `computer`, `acsearch`, `achome`, `acback`, `acforward`, `acstop`, `acrefresh`, `acbookmarks`, `power`, `brightnessdown`, `brightnessup`, `displayswitch`, `kbdillumtoggle`, `kbdillumdown`, `kbdillumup`, `eject`, `sleep`, `alterase`, `sysreq`, `cancel`, `clear`, `prior`, `return2`, `separator`, `out`, `oper`, `clearagain`, `crsel`, `exsel`, `kp00`, `kp000`, `thsousandsseparator`, `decimalseparator`, `currencyunit`, `currencysubunit`, `app1`, `app2`, `unknown`

## `love.math`

- `love.math.colorFromBytes(number rb, number gb, number bb, number ab=nil) -> number r, number g, number b, number a`
- `love.math.colorToBytes(number r, number g, number b, number a=nil) -> number rb, number gb, number bb, number ab`
- `love.math.gammaToLinear(number r, number g, number b) -> number lr, number lg, number lb`
- `love.math.gammaToLinear(table color) -> number lr, number lg, number lb`
- `love.math.gammaToLinear(number c) -> number lc`
- `love.math.getRandomSeed() -> number low, number high`
- `love.math.getRandomState() -> string state`
- `love.math.isConvex(table vertices) -> boolean convex`
- `love.math.isConvex(number x1, number y1, number x2, number y2, number ...) -> boolean convex`
- `love.math.linearToGamma(number lr, number lg, number lb) -> number cr, number cg, number cb`
- `love.math.linearToGamma(table color) -> number cr, number cg, number cb`
- `love.math.linearToGamma(number lc) -> number c`
- `love.math.newBezierCurve(table vertices) -> BezierCurve curve`
- `love.math.newBezierCurve(number x1, number y1, number x2, number y2, number ...) -> BezierCurve curve`
- `love.math.newRandomGenerator() -> RandomGenerator rng`
- `love.math.newRandomGenerator(number seed) -> RandomGenerator rng`
- `love.math.newRandomGenerator(number low, number high) -> RandomGenerator rng`
- `love.math.newTransform() -> Transform transform`
- `love.math.newTransform(number x, number y, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> Transform transform`
- `love.math.noise(number x) -> number value`
- `love.math.noise(number x, number y) -> number value`
- `love.math.noise(number x, number y, number z) -> number value`
- `love.math.noise(number x, number y, number z, number w) -> number value`
- `love.math.random() -> number number`
- `love.math.random(number max) -> number number`
- `love.math.random(number min, number max) -> number number`
- `love.math.randomNormal(number stddev=1, number mean=0) -> number number`
- `love.math.setRandomSeed(number seed)`
- `love.math.setRandomSeed(number low, number high)`
- `love.math.setRandomState(string state)`
- `love.math.triangulate(table polygon) -> table triangles`
- `love.math.triangulate(number x1, number y1, number x2, number y2, number x3, number y3) -> table triangles`

### `BezierCurve`

Supertypes: `Object`

- `BezierCurve:evaluate(number t) -> number x, number y`
- `BezierCurve:getControlPoint(number i) -> number x, number y`
- `BezierCurve:getControlPointCount() -> number count`
- `BezierCurve:getDegree() -> number degree`
- `BezierCurve:getDerivative() -> BezierCurve derivative`
- `BezierCurve:getSegment(number startpoint, number endpoint) -> BezierCurve curve`
- `BezierCurve:insertControlPoint(number x, number y, number i=-1)`
- `BezierCurve:removeControlPoint(number index)`
- `BezierCurve:render(number depth=5) -> table coordinates`
- `BezierCurve:renderSegment(number startpoint, number endpoint, number depth=5) -> table coordinates`
- `BezierCurve:rotate(number angle, number ox=0, number oy=0)`
- `BezierCurve:scale(number s, number ox=0, number oy=0)`
- `BezierCurve:setControlPoint(number i, number x, number y)`
- `BezierCurve:translate(number dx, number dy)`

### `RandomGenerator`

Supertypes: `Object`

- `RandomGenerator:getSeed() -> number low, number high`
- `RandomGenerator:getState() -> string state`
- `RandomGenerator:random() -> number number`
- `RandomGenerator:random(number max) -> number number`
- `RandomGenerator:random(number min, number max) -> number number`
- `RandomGenerator:randomNormal(number stddev=1, number mean=0) -> number number`
- `RandomGenerator:setSeed(number seed)`
- `RandomGenerator:setSeed(number low, number high)`
- `RandomGenerator:setState(string state)`

### `Transform`

Supertypes: `Object`

- `Transform:apply(Transform other) -> Transform transform`
- `Transform:clone() -> Transform clone`
- `Transform:getMatrix() -> number e1_1, number e1_2, number e1_3, number e1_4, number e2_1, number e2_2, number e2_3, number e2_4, number e3_1, number e3_2, number e3_3, number e3_4, number e4_1, number e4_2, number e4_3, number e4_4`
- `Transform:inverse() -> Transform inverse`
- `Transform:inverseTransformPoint(number localX, number localY) -> number globalX, number globalY`
- `Transform:isAffine2DTransform() -> boolean affine`
- `Transform:reset() -> Transform transform`
- `Transform:rotate(number angle) -> Transform transform`
- `Transform:scale(number sx, number sy=sx) -> Transform transform`
- `Transform:setMatrix(number e1_1, number e1_2, number e1_3, number e1_4, number e2_1, number e2_2, number e2_3, number e2_4, number e3_1, number e3_2, number e3_3, number e3_4, number e4_1, number e4_2, number e4_3, number e4_4) -> Transform transform`
- `Transform:setMatrix(MatrixLayout layout, number e1_1, number e1_2, number e1_3, number e1_4, number e2_1, number e2_2, number e2_3, number e2_4, number e3_1, number e3_2, number e3_3, number e3_4, number e4_1, number e4_2, number e4_3, number e4_4) -> Transform transform`
- `Transform:setMatrix(MatrixLayout layout, table matrix) -> Transform transform`
- `Transform:setMatrix(MatrixLayout layout, table matrix) -> Transform transform`
- `Transform:setTransformation(number x, number y, number angle=0, number sx=1, number sy=sx, number ox=0, number oy=0, number kx=0, number ky=0) -> Transform transform`
- `Transform:shear(number kx, number ky) -> Transform transform`
- `Transform:transformPoint(number globalX, number globalY) -> number localX, number localY`
- `Transform:translate(number dx, number dy) -> Transform transform`

### `MatrixLayout`

`row`, `column`

## `love.mouse`

- `love.mouse.getCursor() -> Cursor cursor`
- `love.mouse.getPosition() -> number x, number y`
- `love.mouse.getRelativeMode() -> boolean enabled`
- `love.mouse.getSystemCursor(CursorType ctype) -> Cursor cursor`
- `love.mouse.getX() -> number x`
- `love.mouse.getY() -> number y`
- `love.mouse.isCursorSupported() -> boolean supported`
- `love.mouse.isDown(number button, number ...) -> boolean down`
- `love.mouse.isGrabbed() -> boolean grabbed`
- `love.mouse.isVisible() -> boolean visible`
- `love.mouse.newCursor(ImageData imageData, number hotx=0, number hoty=0) -> Cursor cursor`
- `love.mouse.newCursor(string filename, number hotx=0, number hoty=0) -> Cursor cursor`
- `love.mouse.newCursor(FileData fileData, number hotx=0, number hoty=0) -> Cursor cursor`
- `love.mouse.setCursor(Cursor cursor)`
- `love.mouse.setCursor()`
- `love.mouse.setGrabbed(boolean grab)`
- `love.mouse.setPosition(number x, number y)`
- `love.mouse.setRelativeMode(boolean enable)`
- `love.mouse.setVisible(boolean visible)`
- `love.mouse.setX(number x)`
- `love.mouse.setY(number y)`

### `Cursor`

Supertypes: `Object`

- `Cursor:getType() -> CursorType ctype`

### `CursorType`

`image`, `arrow`, `ibeam`, `wait`, `waitarrow`, `crosshair`, `sizenwse`, `sizenesw`, `sizewe`, `sizens`, `sizeall`, `no`, `hand`

## `love.physics`

- `love.physics.getDistance(Fixture fixture1, Fixture fixture2) -> number distance, number x1, number y1, number x2, number y2`
- `love.physics.getMeter() -> number scale`
- `love.physics.newBody(World world, number x=0, number y=0, BodyType type='static') -> Body body`
- `love.physics.newChainShape(boolean loop, number x1, number y1, number x2, number y2, number ...) -> ChainShape shape`
- `love.physics.newChainShape(boolean loop, table points) -> ChainShape shape`
- `love.physics.newCircleShape(number radius) -> CircleShape shape`
- `love.physics.newCircleShape(number x, number y, number radius) -> CircleShape shape`
- `love.physics.newDistanceJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, boolean collideConnected=false) -> DistanceJoint joint`
- `love.physics.newEdgeShape(number x1, number y1, number x2, number y2) -> EdgeShape shape`
- `love.physics.newFixture(Body body, Shape shape, number density=1) -> Fixture fixture`
- `love.physics.newFrictionJoint(Body body1, Body body2, number x, number y, boolean collideConnected=false) -> FrictionJoint joint`
- `love.physics.newFrictionJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, boolean collideConnected=false) -> FrictionJoint joint`
- `love.physics.newGearJoint(Joint joint1, Joint joint2, number ratio=1, boolean collideConnected=false) -> GearJoint joint`
- `love.physics.newMotorJoint(Body body1, Body body2, number correctionFactor=0.3) -> MotorJoint joint`
- `love.physics.newMotorJoint(Body body1, Body body2, number correctionFactor=0.3, boolean collideConnected=false) -> MotorJoint joint`
- `love.physics.newMouseJoint(Body body, number x, number y) -> MouseJoint joint`
- `love.physics.newPolygonShape(number x1, number y1, number x2, number y2, number x3, number y3, number ...) -> PolygonShape shape`
- `love.physics.newPolygonShape(table vertices) -> PolygonShape shape`
- `love.physics.newPrismaticJoint(Body body1, Body body2, number x, number y, number ax, number ay, boolean collideConnected=false) -> PrismaticJoint joint`
- `love.physics.newPrismaticJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, number ax, number ay, boolean collideConnected=false) -> PrismaticJoint joint`
- `love.physics.newPrismaticJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, number ax, number ay, boolean collideConnected=false, number referenceAngle=0) -> PrismaticJoint joint`
- `love.physics.newPulleyJoint(Body body1, Body body2, number gx1, number gy1, number gx2, number gy2, number x1, number y1, number x2, number y2, number ratio=1, boolean collideConnected=true) -> PulleyJoint joint`
- `love.physics.newRectangleShape(number width, number height) -> PolygonShape shape`
- `love.physics.newRectangleShape(number x, number y, number width, number height, number angle=0) -> PolygonShape shape`
- `love.physics.newRevoluteJoint(Body body1, Body body2, number x, number y, boolean collideConnected=false) -> RevoluteJoint joint`
- `love.physics.newRevoluteJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, boolean collideConnected=false, number referenceAngle=0) -> RevoluteJoint joint`
- `love.physics.newRopeJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, number maxLength, boolean collideConnected=false) -> RopeJoint joint`
- `love.physics.newWeldJoint(Body body1, Body body2, number x, number y, boolean collideConnected=false) -> WeldJoint joint`
- `love.physics.newWeldJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, boolean collideConnected=false) -> WeldJoint joint`
- `love.physics.newWeldJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, boolean collideConnected=false, number referenceAngle=0) -> WeldJoint joint`
- `love.physics.newWheelJoint(Body body1, Body body2, number x, number y, number ax, number ay, boolean collideConnected=false) -> WheelJoint joint`
- `love.physics.newWheelJoint(Body body1, Body body2, number x1, number y1, number x2, number y2, number ax, number ay, boolean collideConnected=false) -> WheelJoint joint`
- `love.physics.newWorld(number xg=0, number yg=0, boolean sleep=true) -> World world`
- `love.physics.setMeter(number scale)`

### `Body`

Supertypes: `Object`

- `Body:applyAngularImpulse(number impulse)`
- `Body:applyForce(number fx, number fy)`
- `Body:applyForce(number fx, number fy, number x, number y)`
- `Body:applyLinearImpulse(number ix, number iy)`
- `Body:applyLinearImpulse(number ix, number iy, number x, number y)`
- `Body:applyTorque(number torque)`
- `Body:destroy()`
- `Body:getAngle() -> number angle`
- `Body:getAngularDamping() -> number damping`
- `Body:getAngularVelocity() -> number w`
- `Body:getContacts() -> table contacts`
- `Body:getFixtures() -> table fixtures`
- `Body:getGravityScale() -> number scale`
- `Body:getInertia() -> number inertia`
- `Body:getJoints() -> table joints`
- `Body:getLinearDamping() -> number damping`
- `Body:getLinearVelocity() -> number x, number y`
- `Body:getLinearVelocityFromLocalPoint(number x, number y) -> number vx, number vy`
- `Body:getLinearVelocityFromWorldPoint(number x, number y) -> number vx, number vy`
- `Body:getLocalCenter() -> number x, number y`
- `Body:getLocalPoint(number worldX, number worldY) -> number localX, number localY`
- `Body:getLocalPoints(number x1, number y1, number x2, number y2, number ...) -> number x1, number y1, number x2, number y2, number ...`
- `Body:getLocalVector(number worldX, number worldY) -> number localX, number localY`
- `Body:getMass() -> number mass`
- `Body:getMassData() -> number x, number y, number mass, number inertia`
- `Body:getPosition() -> number x, number y`
- `Body:getTransform() -> number x, number y, number angle`
- `Body:getType() -> BodyType type`
- `Body:getUserData() -> any value`
- `Body:getWorld() -> World world`
- `Body:getWorldCenter() -> number x, number y`
- `Body:getWorldPoint(number localX, number localY) -> number worldX, number worldY`
- `Body:getWorldPoints(number x1, number y1, number x2, number y2) -> number x1, number y1, number x2, number y2`
- `Body:getWorldVector(number localX, number localY) -> number worldX, number worldY`
- `Body:getX() -> number x`
- `Body:getY() -> number y`
- `Body:isActive() -> boolean status`
- `Body:isAwake() -> boolean status`
- `Body:isBullet() -> boolean status`
- `Body:isDestroyed() -> boolean destroyed`
- `Body:isFixedRotation() -> boolean fixed`
- `Body:isSleepingAllowed() -> boolean allowed`
- `Body:isTouching(Body otherbody) -> boolean touching`
- `Body:resetMassData()`
- `Body:setActive(boolean active)`
- `Body:setAngle(number angle)`
- `Body:setAngularDamping(number damping)`
- `Body:setAngularVelocity(number w)`
- `Body:setAwake(boolean awake)`
- `Body:setBullet(boolean status)`
- `Body:setFixedRotation(boolean isFixed)`
- `Body:setGravityScale(number scale)`
- `Body:setInertia(number inertia)`
- `Body:setLinearDamping(number ld)`
- `Body:setLinearVelocity(number x, number y)`
- `Body:setMass(number mass)`
- `Body:setMassData(number x, number y, number mass, number inertia)`
- `Body:setPosition(number x, number y)`
- `Body:setSleepingAllowed(boolean allowed)`
- `Body:setTransform(number x, number y, number angle)`
- `Body:setType(BodyType type)`
- `Body:setUserData(any value)`
- `Body:setX(number x)`
- `Body:setY(number y)`

### `ChainShape`

Supertypes: `Shape`, `Object`

- `ChainShape:getChildEdge(number index) -> EdgeShape shape`
- `ChainShape:getNextVertex() -> number x, number y`
- `ChainShape:getPoint(number index) -> number x, number y`
- `ChainShape:getPoints() -> number x1, number y1, number x2, number y2`
- `ChainShape:getPreviousVertex() -> number x, number y`
- `ChainShape:getVertexCount() -> number count`
- `ChainShape:setNextVertex(number x, number y)`
- `ChainShape:setPreviousVertex(number x, number y)`

### `CircleShape`

Supertypes: `Shape`, `Object`

- `CircleShape:getPoint() -> number x, number y`
- `CircleShape:getRadius() -> number radius`
- `CircleShape:setPoint(number x, number y)`
- `CircleShape:setRadius(number radius)`

### `Contact`

Supertypes: `Object`

- `Contact:getChildren() -> number indexA, number indexB`
- `Contact:getFixtures() -> Fixture fixtureA, Fixture fixtureB`
- `Contact:getFriction() -> number friction`
- `Contact:getNormal() -> number nx, number ny`
- `Contact:getPositions() -> number x1, number y1, number x2, number y2`
- `Contact:getRestitution() -> number restitution`
- `Contact:isEnabled() -> boolean enabled`
- `Contact:isTouching() -> boolean touching`
- `Contact:resetFriction()`
- `Contact:resetRestitution()`
- `Contact:setEnabled(boolean enabled)`
- `Contact:setFriction(number friction)`
- `Contact:setRestitution(number restitution)`

### `DistanceJoint`

Supertypes: `Joint`, `Object`

- `DistanceJoint:getDampingRatio() -> number ratio`
- `DistanceJoint:getFrequency() -> number Hz`
- `DistanceJoint:getLength() -> number l`
- `DistanceJoint:setDampingRatio(number ratio)`
- `DistanceJoint:setFrequency(number Hz)`
- `DistanceJoint:setLength(number l)`

### `EdgeShape`

Supertypes: `Shape`, `Object`

- `EdgeShape:getNextVertex() -> number x, number y`
- `EdgeShape:getPoints() -> number x1, number y1, number x2, number y2`
- `EdgeShape:getPreviousVertex() -> number x, number y`
- `EdgeShape:setNextVertex(number x, number y)`
- `EdgeShape:setPreviousVertex(number x, number y)`

### `Fixture`

Supertypes: `Object`

- `Fixture:destroy()`
- `Fixture:getBody() -> Body body`
- `Fixture:getBoundingBox(number index=1) -> number topLeftX, number topLeftY, number bottomRightX, number bottomRightY`
- `Fixture:getCategory() -> number ...`
- `Fixture:getDensity() -> number density`
- `Fixture:getFilterData() -> number categories, number mask, number group`
- `Fixture:getFriction() -> number friction`
- `Fixture:getGroupIndex() -> number group`
- `Fixture:getMask() -> number ...`
- `Fixture:getMassData() -> number x, number y, number mass, number inertia`
- `Fixture:getRestitution() -> number restitution`
- `Fixture:getShape() -> Shape shape`
- `Fixture:getUserData() -> any value`
- `Fixture:isDestroyed() -> boolean destroyed`
- `Fixture:isSensor() -> boolean sensor`
- `Fixture:rayCast(number x1, number y1, number x2, number y2, number maxFraction, number childIndex=1) -> number xn, number yn, number fraction`
- `Fixture:setCategory(number ...)`
- `Fixture:setDensity(number density)`
- `Fixture:setFilterData(number categories, number mask, number group)`
- `Fixture:setFriction(number friction)`
- `Fixture:setGroupIndex(number group)`
- `Fixture:setMask(number ...)`
- `Fixture:setRestitution(number restitution)`
- `Fixture:setSensor(boolean sensor)`
- `Fixture:setUserData(any value)`
- `Fixture:testPoint(number x, number y) -> boolean isInside`

### `FrictionJoint`

Supertypes: `Joint`, `Object`

- `FrictionJoint:getMaxForce() -> number force`
- `FrictionJoint:getMaxTorque() -> number torque`
- `FrictionJoint:setMaxForce(number maxForce)`
- `FrictionJoint:setMaxTorque(number torque)`

### `GearJoint`

Supertypes: `Joint`, `Object`

- `GearJoint:getJoints() -> Joint joint1, Joint joint2`
- `GearJoint:getRatio() -> number ratio`
- `GearJoint:setRatio(number ratio)`

### `Joint`

Supertypes: `Object`

- `Joint:destroy()`
- `Joint:getAnchors() -> number x1, number y1, number x2, number y2`
- `Joint:getBodies() -> Body bodyA, Body bodyB`
- `Joint:getCollideConnected() -> boolean c`
- `Joint:getReactionForce(number x) -> number x, number y`
- `Joint:getReactionTorque(number invdt) -> number torque`
- `Joint:getType() -> JointType type`
- `Joint:getUserData() -> any value`
- `Joint:isDestroyed() -> boolean destroyed`
- `Joint:setUserData(any value)`

### `MotorJoint`

Supertypes: `Joint`, `Object`

- `MotorJoint:getAngularOffset() -> number angleoffset`
- `MotorJoint:getLinearOffset() -> number x, number y`
- `MotorJoint:setAngularOffset(number angleoffset)`
- `MotorJoint:setLinearOffset(number x, number y)`

### `MouseJoint`

Supertypes: `Joint`, `Object`

- `MouseJoint:getDampingRatio() -> number ratio`
- `MouseJoint:getFrequency() -> number freq`
- `MouseJoint:getMaxForce() -> number f`
- `MouseJoint:getTarget() -> number x, number y`
- `MouseJoint:setDampingRatio(number ratio)`
- `MouseJoint:setFrequency(number freq)`
- `MouseJoint:setMaxForce(number f)`
- `MouseJoint:setTarget(number x, number y)`

### `PolygonShape`

Supertypes: `Shape`, `Object`

- `PolygonShape:getPoints() -> number x1, number y1, number x2, number y2`

### `PrismaticJoint`

Supertypes: `Joint`, `Object`

- `PrismaticJoint:areLimitsEnabled() -> boolean enabled`
- `PrismaticJoint:getAxis() -> number x, number y`
- `PrismaticJoint:getJointSpeed() -> number s`
- `PrismaticJoint:getJointTranslation() -> number t`
- `PrismaticJoint:getLimits() -> number lower, number upper`
- `PrismaticJoint:getLowerLimit() -> number lower`
- `PrismaticJoint:getMaxMotorForce() -> number f`
- `PrismaticJoint:getMotorForce(number invdt) -> number force`
- `PrismaticJoint:getMotorSpeed() -> number s`
- `PrismaticJoint:getReferenceAngle() -> number angle`
- `PrismaticJoint:getUpperLimit() -> number upper`
- `PrismaticJoint:isMotorEnabled() -> boolean enabled`
- `PrismaticJoint:setLimits(number lower, number upper)`
- `PrismaticJoint:setLimitsEnabled() -> boolean enable`
- `PrismaticJoint:setLowerLimit(number lower)`
- `PrismaticJoint:setMaxMotorForce(number f)`
- `PrismaticJoint:setMotorEnabled(boolean enable)`
- `PrismaticJoint:setMotorSpeed(number s)`
- `PrismaticJoint:setUpperLimit(number upper)`

### `PulleyJoint`

Supertypes: `Joint`, `Object`

- `PulleyJoint:getConstant() -> number length`
- `PulleyJoint:getGroundAnchors() -> number a1x, number a1y, number a2x, number a2y`
- `PulleyJoint:getLengthA() -> number length`
- `PulleyJoint:getLengthB() -> number length`
- `PulleyJoint:getMaxLengths() -> number len1, number len2`
- `PulleyJoint:getRatio() -> number ratio`
- `PulleyJoint:setConstant(number length)`
- `PulleyJoint:setMaxLengths(number max1, number max2)`
- `PulleyJoint:setRatio(number ratio)`

### `RevoluteJoint`

Supertypes: `Joint`, `Object`

- `RevoluteJoint:areLimitsEnabled() -> boolean enabled`
- `RevoluteJoint:getJointAngle() -> number angle`
- `RevoluteJoint:getJointSpeed() -> number s`
- `RevoluteJoint:getLimits() -> number lower, number upper`
- `RevoluteJoint:getLowerLimit() -> number lower`
- `RevoluteJoint:getMaxMotorTorque() -> number f`
- `RevoluteJoint:getMotorSpeed() -> number s`
- `RevoluteJoint:getMotorTorque() -> number f`
- `RevoluteJoint:getReferenceAngle() -> number angle`
- `RevoluteJoint:getUpperLimit() -> number upper`
- `RevoluteJoint:hasLimitsEnabled() -> boolean enabled`
- `RevoluteJoint:isMotorEnabled() -> boolean enabled`
- `RevoluteJoint:setLimits(number lower, number upper)`
- `RevoluteJoint:setLimitsEnabled(boolean enable)`
- `RevoluteJoint:setLowerLimit(number lower)`
- `RevoluteJoint:setMaxMotorTorque(number f)`
- `RevoluteJoint:setMotorEnabled(boolean enable)`
- `RevoluteJoint:setMotorSpeed(number s)`
- `RevoluteJoint:setUpperLimit(number upper)`

### `RopeJoint`

Supertypes: `Joint`, `Object`

- `RopeJoint:getMaxLength() -> number maxLength`
- `RopeJoint:setMaxLength(number maxLength)`

### `Shape`

Supertypes: `Object`

- `Shape:computeAABB(number tx, number ty, number tr, number childIndex=1) -> number topLeftX, number topLeftY, number bottomRightX, number bottomRightY`
- `Shape:computeMass(number density) -> number x, number y, number mass, number inertia`
- `Shape:getChildCount() -> number count`
- `Shape:getRadius() -> number radius`
- `Shape:getType() -> ShapeType type`
- `Shape:rayCast(number x1, number y1, number x2, number y2, number maxFraction, number tx, number ty, number tr, number childIndex=1) -> number xn, number yn, number fraction`
- `Shape:testPoint(number tx, number ty, number tr, number x, number y) -> boolean hit`

### `WeldJoint`

Supertypes: `Joint`, `Object`

- `WeldJoint:getDampingRatio() -> number ratio`
- `WeldJoint:getFrequency() -> number freq`
- `WeldJoint:getReferenceAngle() -> number angle`
- `WeldJoint:setDampingRatio(number ratio)`
- `WeldJoint:setFrequency(number freq)`

### `WheelJoint`

Supertypes: `Joint`, `Object`

- `WheelJoint:getAxis() -> number x, number y`
- `WheelJoint:getJointSpeed() -> number speed`
- `WheelJoint:getJointTranslation() -> number position`
- `WheelJoint:getMaxMotorTorque() -> number maxTorque`
- `WheelJoint:getMotorSpeed() -> number speed`
- `WheelJoint:getMotorTorque(number invdt) -> number torque`
- `WheelJoint:getSpringDampingRatio() -> number ratio`
- `WheelJoint:getSpringFrequency() -> number freq`
- `WheelJoint:isMotorEnabled() -> boolean on`
- `WheelJoint:setMaxMotorTorque(number maxTorque)`
- `WheelJoint:setMotorEnabled(boolean enable)`
- `WheelJoint:setMotorSpeed(number speed)`
- `WheelJoint:setSpringDampingRatio(number ratio)`
- `WheelJoint:setSpringFrequency(number freq)`

### `World`

Supertypes: `Object`

- `World:destroy()`
- `World:getBodies() -> table bodies`
- `World:getBodyCount() -> number n`
- `World:getCallbacks() -> function beginContact, function endContact, function preSolve, function postSolve`
- `World:getContactCount() -> number n`
- `World:getContactFilter() -> function contactFilter`
- `World:getContacts() -> table contacts`
- `World:getGravity() -> number x, number y`
- `World:getJointCount() -> number n`
- `World:getJoints() -> table joints`
- `World:isDestroyed() -> boolean destroyed`
- `World:isLocked() -> boolean locked`
- `World:isSleepingAllowed() -> boolean allow`
- `World:queryBoundingBox(number topLeftX, number topLeftY, number bottomRightX, number bottomRightY, function callback)`
- `World:rayCast(number x1, number y1, number x2, number y2, function callback)`
- `World:setCallbacks(function beginContact, function endContact, function preSolve=nil, function postSolve=nil)`
- `World:setContactFilter(function filter)`
- `World:setGravity(number x, number y)`
- `World:setSleepingAllowed(boolean allow)`
- `World:translateOrigin(number x, number y)`
- `World:update(number dt, number velocityiterations=8, number positioniterations=3)`

### `BodyType`

`static`, `dynamic`, `kinematic`

### `JointType`

`distance`, `friction`, `gear`, `mouse`, `prismatic`, `pulley`, `revolute`, `rope`, `weld`

### `ShapeType`

`circle`, `polygon`, `edge`, `chain`

## `love.sound`

- `love.sound.newDecoder(File file, number buffer=2048) -> Decoder decoder`
- `love.sound.newDecoder(string filename, number buffer=2048) -> Decoder decoder`
- `love.sound.newSoundData(string filename) -> SoundData soundData`
- `love.sound.newSoundData(File file) -> SoundData soundData`
- `love.sound.newSoundData(Decoder decoder) -> SoundData soundData`
- `love.sound.newSoundData(number samples, number rate=44100, number bits=16, number channels=2) -> SoundData soundData`

### `Decoder`

Supertypes: `Object`

- `Decoder:clone() -> Decoder decoder`
- `Decoder:decode() -> SoundData soundData`
- `Decoder:getBitDepth() -> number bitDepth`
- `Decoder:getChannelCount() -> number channels`
- `Decoder:getDuration() -> number duration`
- `Decoder:getSampleRate() -> number rate`
- `Decoder:seek(number offset)`

### `SoundData`

Supertypes: `Data`, `Object`

- `SoundData:getBitDepth() -> number bitdepth`
- `SoundData:getChannelCount() -> number channels`
- `SoundData:getDuration() -> number duration`
- `SoundData:getSample(number i) -> number sample`
- `SoundData:getSample(number i, number channel) -> number sample`
- `SoundData:getSampleCount() -> number count`
- `SoundData:getSampleRate() -> number rate`
- `SoundData:setSample(number i, number sample)`
- `SoundData:setSample(number i, number channel, number sample)`

## `love.system`

- `love.system.getClipboardText() -> string text`
- `love.system.getOS() -> string osString`
- `love.system.getPowerInfo() -> PowerState state, number percent, number seconds`
- `love.system.getProcessorCount() -> number processorCount`
- `love.system.hasBackgroundMusic() -> boolean backgroundmusic`
- `love.system.openURL(string url) -> boolean success`
- `love.system.setClipboardText(string text)`
- `love.system.vibrate(number seconds=0.5)`

### `PowerState`

`unknown`, `battery`, `nobattery`, `charging`, `charged`

## `love.thread`

- `love.thread.getChannel(string name) -> Channel channel`
- `love.thread.newChannel() -> Channel channel`
- `love.thread.newThread(string filename) -> Thread thread`
- `love.thread.newThread(FileData fileData) -> Thread thread`
- `love.thread.newThread(string codestring) -> Thread thread`

### `Channel`

Supertypes: `Object`

- `Channel:clear()`
- `Channel:demand() -> Variant value`
- `Channel:demand(number timeout) -> Variant value`
- `Channel:getCount() -> number count`
- `Channel:hasRead(number id) -> boolean hasread`
- `Channel:peek() -> Variant value`
- `Channel:performAtomic(function func, any ...) -> any ret1, any ...`
- `Channel:pop() -> Variant value`
- `Channel:push(Variant value) -> number id`
- `Channel:supply(Variant value) -> boolean success`
- `Channel:supply(Variant value, number timeout) -> boolean success`

### `Thread`

Supertypes: `Object`

- `Thread:getError() -> string err`
- `Thread:isRunning() -> boolean value`
- `Thread:start()`
- `Thread:start(Variant ...)`
- `Thread:wait()`

## `love.timer`

- `love.timer.getAverageDelta() -> number delta`
- `love.timer.getDelta() -> number dt`
- `love.timer.getFPS() -> number fps`
- `love.timer.getTime() -> number time`
- `love.timer.sleep(number s)`
- `love.timer.step() -> number dt`

## `love.touch`

- `love.touch.getPosition(light userdata id) -> number x, number y`
- `love.touch.getPressure(light userdata id) -> number pressure`
- `love.touch.getTouches() -> table touches`

## `love.video`

- `love.video.newVideoStream(string filename) -> VideoStream videostream`
- `love.video.newVideoStream(File file) -> VideoStream videostream`

### `VideoStream`

Supertypes: `Object`

- `VideoStream:getFilename() -> string filename`
- `VideoStream:isPlaying() -> boolean playing`
- `VideoStream:pause()`
- `VideoStream:play()`
- `VideoStream:rewind()`
- `VideoStream:seek(number offset)`
- `VideoStream:tell() -> number seconds`

## `love.window`

- `love.window.close()`
- `love.window.fromPixels(number pixelvalue) -> number value`
- `love.window.fromPixels(number px, number py) -> number x, number y`
- `love.window.getDPIScale() -> number scale`
- `love.window.getDesktopDimensions(number displayindex=1) -> number width, number height`
- `love.window.getDisplayCount() -> number count`
- `love.window.getDisplayName(number displayindex=1) -> string name`
- `love.window.getDisplayOrientation(number displayindex=nil) -> DisplayOrientation orientation`
- `love.window.getFullscreen() -> boolean fullscreen, FullscreenType fstype`
- `love.window.getFullscreenModes(number displayindex=1) -> table modes`
- `love.window.getIcon() -> ImageData imagedata`
- `love.window.getMode() -> number width, number height, table flags`
- `love.window.getPosition() -> number x, number y, number displayindex`
- `love.window.getSafeArea() -> number x, number y, number w, number h`
- `love.window.getTitle() -> string title`
- `love.window.getVSync() -> number vsync`
- `love.window.hasFocus() -> boolean focus`
- `love.window.hasMouseFocus() -> boolean focus`
- `love.window.isDisplaySleepEnabled() -> boolean enabled`
- `love.window.isMaximized() -> boolean maximized`
- `love.window.isMinimized() -> boolean minimized`
- `love.window.isOpen() -> boolean open`
- `love.window.isVisible() -> boolean visible`
- `love.window.maximize()`
- `love.window.minimize()`
- `love.window.requestAttention(boolean continuous=false)`
- `love.window.restore()`
- `love.window.setDisplaySleepEnabled(boolean enable)`
- `love.window.setFullscreen(boolean fullscreen) -> boolean success`
- `love.window.setFullscreen(boolean fullscreen, FullscreenType fstype) -> boolean success`
- `love.window.setIcon(ImageData imagedata) -> boolean success`
- `love.window.setMode(number width, number height, table flags) -> boolean success`
- `love.window.setPosition(number x, number y, number displayindex=1)`
- `love.window.setTitle(string title)`
- `love.window.setVSync(number vsync)`
- `love.window.showMessageBox(string title, string message, MessageBoxType type='info', boolean attachtowindow=true) -> boolean success`
- `love.window.showMessageBox(string title, string message, table buttonlist, MessageBoxType type='info', boolean attachtowindow=true) -> number pressedbutton`
- `love.window.toPixels(number value) -> number pixelvalue`
- `love.window.toPixels(number x, number y) -> number px, number py`
- `love.window.updateMode(number width, number height, table settings) -> boolean success`

### `DisplayOrientation`

`unknown`, `landscape`, `landscapeflipped`, `portrait`, `portraitflipped`

### `FullscreenType`

`desktop`, `exclusive`, `normal`

### `MessageBoxType`

`info`, `warning`, `error`

## Callbacks

- `love.conf(table t)`
- `love.directorydropped(string path)`
- `love.displayrotated(number index, DisplayOrientation orientation)`
- `love.draw()`
- `love.errorhandler(string msg) -> function mainLoop`
- `love.filedropped(DroppedFile file)`
- `love.focus(boolean focus)`
- `love.gamepadaxis(Joystick joystick, GamepadAxis axis, number value)`
- `love.gamepadpressed(Joystick joystick, GamepadButton button)`
- `love.gamepadreleased(Joystick joystick, GamepadButton button)`
- `love.joystickadded(Joystick joystick)`
- `love.joystickaxis(Joystick joystick, number axis, number value)`
- `love.joystickhat(Joystick joystick, number hat, JoystickHat direction)`
- `love.joystickpressed(Joystick joystick, number button)`
- `love.joystickreleased(Joystick joystick, number button)`
- `love.joystickremoved(Joystick joystick)`
- `love.keypressed(KeyConstant key, Scancode scancode, boolean isrepeat)`
- `love.keypressed(KeyConstant key, boolean isrepeat)`
- `love.keyreleased(KeyConstant key, Scancode scancode)`
- `love.load(table arg, table unfilteredArg)`
- `love.lowmemory()`
- `love.mousefocus(boolean focus)`
- `love.mousemoved(number x, number y, number dx, number dy, boolean istouch)`
- `love.mousepressed(number x, number y, number button, boolean istouch, number presses)`
- `love.mousereleased(number x, number y, number button, boolean istouch, number presses)`
- `love.quit() -> boolean r`
- `love.resize(number w, number h)`
- `love.run() -> function mainLoop`
- `love.textedited(string text, number start, number length)`
- `love.textinput(string text)`
- `love.threaderror(Thread thread, string errorstr)`
- `love.touchmoved(light userdata id, number x, number y, number dx, number dy, number pressure)`
- `love.touchpressed(light userdata id, number x, number y, number dx, number dy, number pressure)`
- `love.touchreleased(light userdata id, number x, number y, number dx, number dy, number pressure)`
- `love.update(number dt)`
- `love.visible(boolean visible)`
- `love.wheelmoved(number x, number y)`

